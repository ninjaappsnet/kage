import Clocks
import ConcurrencyExtras
import CoreServices
import Foundation
import Testing

@testable import supacode

/// Runs the bundled CLI's `host serve` as a subprocess, the way a viewer does
/// over ssh: requests on stdin, responses and events on stdout, exit on EOF.
@Suite(.serialized)
nonisolated struct RemoteFileServeCLITests {
  /// One serve process with line-level access to its stdout.
  private final class ServeProcess: Sendable {
    let limit = ServeStepLimit()
    private let process = Process()
    private let input = Pipe()
    private let exited: AsyncStream<Int32>
    private let lines: AsyncStream<Data>
    private let nextID = LockIsolated(0)

    init(home: RemoteFileScratchDirectory) throws {
      let executableURL = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
      try #require(FileManager.default.fileExists(atPath: executableURL.path(percentEncoded: false)))
      let output = Pipe()
      process.executableURL = executableURL
      process.arguments = ["host", "serve"]
      process.environment = ProcessInfo.processInfo.environment.merging(
        ["HOME": home.path, "CFFIXED_USER_HOME": home.path, "KAGE_SOCKET_DIRECTORY": home.path]
      ) { _, scratch in scratch }
      process.standardInput = input
      process.standardOutput = output
      process.standardError = FileHandle.nullDevice

      let (exited, exitContinuation) = AsyncStream<Int32>.makeStream()
      self.exited = exited
      process.terminationHandler = { process in
        exitContinuation.yield(process.terminationStatus)
        exitContinuation.finish()
      }
      let (lines, lineContinuation) = AsyncStream<Data>.makeStream()
      self.lines = lines
      let buffer = LockIsolated(Data())
      output.fileHandleForReading.readabilityHandler = { handle in
        let chunk = handle.availableData
        guard !chunk.isEmpty else {
          handle.readabilityHandler = nil
          lineContinuation.finish()
          return
        }
        buffer.withValue { pending in
          pending.append(chunk)
          while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            lineContinuation.yield(Data(pending[pending.startIndex..<newline]))
            pending.removeSubrange(pending.startIndex...newline)
          }
        }
      }
      try process.run()
    }

    func answer<Result: Codable & Sendable>(
      as type: Result.Type, to request: (Int) -> RemoteFileRequest
    ) async throws -> RemoteFileResponse<Result> {
      let id = nextID.withValue { value in
        value += 1
        return value
      }
      let request = request(id)
      var line = try RemoteFileWire.encodeLine(request)
      line.append(UInt8(ascii: "\n"))
      try input.fileHandleForWriting.write(contentsOf: line)
      return try await limit.wait(for: "the answer to \(request.operation.rawValue)") {
        for await line in self.lines {
          let header = try RemoteFileWire.decode(RemoteFileLineHeader.self, from: line)
          try self.keepEvent(line, header)
          guard header.id == id else { continue }
          return try RemoteFileWire.decode(RemoteFileResponse<Result>.self, from: line)
        }
        throw CancellationError()
      }
    }

    func pushed(_ event: RemoteFileEvent) async throws {
      try await limit.wait(for: "the event \(event)") {
        guard !self.limit.eventsSeen.value.contains(event) else { return }
        for await line in self.lines {
          try self.keepEvent(line, RemoteFileWire.decode(RemoteFileLineHeader.self, from: line))
          if self.limit.eventsSeen.value.contains(event) { return }
        }
        throw CancellationError()
      }
    }

    func exitStatusAfterClosingInput() async throws -> Int32? {
      try input.fileHandleForWriting.close()
      return try await limit.wait(for: "the exit after stdin closed") {
        for await status in self.exited { return status }
        return nil
      }
    }

    func kill() { if process.isRunning { process.terminate() } }

    private func keepEvent(_ line: Data, _ header: RemoteFileLineHeader) throws {
      guard header.event != nil else { return }
      let event = try RemoteFileWire.decode(RemoteFileEvent.self, from: line)
      limit.eventsSeen.withValue { $0.append(event) }
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func aStepThatNeverEndsNamesItselfAndTheEventsSeen() async {
    let limit = ServeStepLimit(clock: ImmediateClock())
    let seen = RemoteFileEvent.treeChanged(root: "/repo")
    limit.eventsSeen.setValue([seen])
    let exceeded = await #expect(throws: ServeStepLimit.Exceeded.self) {
      try await limit.wait(for: "the answer to watch") { for await _ in AsyncStream<Void>.never {} }
    }
    #expect(exceeded?.description == "Waited 12.0 seconds for the answer to watch. Events seen: \(seen).")
  }

  @Test(.timeLimit(.minutes(2)))
  func servesRequestsPushesChangesAndExitsOnEOF() async throws {
    let scratch = try RemoteFileScratchDirectory()
    defer { scratch.remove() }
    let home = try RemoteFileScratchDirectory()
    defer { home.remove() }
    try scratch.makeFile("readme.txt", contents: "hi")
    let watched = try scratch.makeDirectory("watched")
    let serve = try ServeProcess(home: home)
    defer { serve.kill() }

    let hello = try await serve.answer(as: RemoteFileHelloResult.self) { .hello(id: $0) }
    #expect(hello.result?.protocolVersion == 1)
    #expect(
      hello.result?.kageVersion == Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)

    let list = try await serve.answer(as: RemoteFileListResult.self) {
      .list(id: $0, path: scratch.path, showHidden: false)
    }
    #expect(Set(list.result?.entries.map(\.name) ?? []) == ["readme.txt", "watched"])

    let written = scratch.appending("written.txt")
    let write = try await serve.answer(as: RemoteFileWriteResult.self) {
      .write(id: $0, path: written, data: Data("from viewer".utf8), expectedMtime: nil)
    }
    #expect(write.isSuccess)
    let read = try await serve.answer(as: RemoteFileReadResult.self) {
      .read(id: $0, path: written, maxBytes: 1024)
    }
    #expect(read.result?.data == Data("from viewer".utf8))
    #expect(read.result?.mtime == write.result?.mtime)

    let macOS = try #require(MacOSFolderEvents(folder: watched))
    defer { macOS.stop() }
    let watch = try await serve.answer(as: RemoteFileEmptyResult.self) { .watch(id: $0, paths: [watched]) }
    #expect(watch.isSuccess)
    try scratch.makeFile("watched/touched.txt", contents: "x")
    let macOSLimit = Duration.seconds(20)
    guard await serveEventually(timeout: macOSLimit, { macOS.reportedChange.value }) else {
      try #require(try await serve.exitStatusAfterClosingInput() == 0)
      try Test.cancel("macOS held the file event back for \(macOSLimit), so the push of a change was not checked.")
    }
    try await serve.pushed(.changed(paths: [watched]))
    #expect(serve.limit.eventsSeen.value.contains(.treeChanged(root: watched)))

    #expect(try await serve.exitStatusAfterClosingInput() == 0)
  }
}

nonisolated struct ServeStepLimit: Sendable {
  struct Exceeded: Error, CustomStringConvertible {
    let step: String
    let limit: Duration
    let eventsSeen: [RemoteFileEvent]

    var description: String {
      let events = eventsSeen.isEmpty ? "none" : eventsSeen.map { "\($0)" }.joined(separator: ", ")
      return "Waited \(limit) for \(step). Events seen: \(events)."
    }
  }

  var clock: any Clock<Duration> = ContinuousClock()
  var duration: Duration = .seconds(12)
  let eventsSeen = LockIsolated<[RemoteFileEvent]>([])

  func wait<Value: Sendable>(
    for step: String, _ operation: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    try await withThrowingTaskGroup(of: Value.self) { group in
      defer { group.cancelAll() }
      group.addTask { try await operation() }
      group.addTask {
        try await clock.sleep(for: duration)
        throw Exceeded(step: step, limit: duration, eventsSeen: eventsSeen.value)
      }
      guard let value = try await group.next() else { throw CancellationError() }
      return value
    }
  }
}

nonisolated final class MacOSFolderEvents: @unchecked Sendable {
  let reportedChange = LockIsolated(false)
  private let folder: String
  private var stream: FSEventStreamRef?

  init?(folder: String) {
    self.folder = folder
    var context = FSEventStreamContext(
      version: 0,
      info: Unmanaged.passUnretained(self).toOpaque(),
      retain: { info in
        guard let info else { return nil }
        return UnsafeRawPointer(Unmanaged<MacOSFolderEvents>.fromOpaque(info).retain().toOpaque())
      },
      release: { info in
        guard let info else { return }
        Unmanaged<MacOSFolderEvents>.fromOpaque(info).release()
      },
      copyDescription: nil
    )
    let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
      guard let info else { return }
      let events = Unmanaged<MacOSFolderEvents>.fromOpaque(info).takeUnretainedValue()
      let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
      guard paths.contains(where: { $0 == events.folder || $0 == events.folder + "/" }) else { return }
      events.reportedChange.setValue(true)
    }
    guard
      let stream = FSEventStreamCreate(
        nil, callback, &context, [folder] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2,
        FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot))
    else { return nil }
    FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "net.ninjaapps.kage.tests.macos-folder-events"))
    self.stream = stream
    guard FSEventStreamStart(stream) else {
      stop()
      return nil
    }
  }

  func stop() {
    guard let stream else { return }
    self.stream = nil
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
  }
}
