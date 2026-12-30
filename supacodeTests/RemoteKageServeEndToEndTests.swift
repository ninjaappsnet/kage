import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// The viewer side against the real host side: `RemoteKageServeSession` runs the
/// bundled CLI's `host serve` through the injectable launcher (locally, instead
/// of over ssh) and `RemoteFileSystemSource` lists, reads, writes and watches
/// through it.
@Suite(.serialized)
nonisolated struct RemoteKageServeEndToEndTests {
  @Test(.timeLimit(.minutes(2)))
  func browsesEditsConflictsAndFollowsChangesThroughTheRealCLI() async throws {
    let executableURL = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    try #require(FileManager.default.fileExists(atPath: executableURL.path(percentEncoded: false)))
    let scratch = try RemoteFileScratchDirectory()
    defer { scratch.remove() }
    try scratch.makeFile("notes.md", contents: "# Notes")
    let watched = try scratch.makeDirectory("watched")

    let host = WatchedHost(
      real: .process(executableURL: executableURL, arguments: RemoteKageServeCommand.arguments))
    let session = RemoteKageServeSession(launcher: host.launcher, clock: ContinuousClock())
    let source = RemoteFileSystemSource(hostID: UUID(), session: session)
    await session.retain()
    defer { Task { await session.shutdown() } }

    let root = URL(filePath: scratch.path, directoryHint: .isDirectory)
    let entries = try await source.list(root, showsHiddenFiles: false)
    #expect(Set(entries.map(\.name)) == ["notes.md", "watched"])
    #expect(entries.first { $0.name == "watched" }?.kind == .directory)
    #expect(await session.status == .connected)

    let notes = root.appending(path: "notes.md")
    let read = try await source.read(notes, maxBytes: 1024)
    #expect(read.data == Data("# Notes".utf8))

    // Save over the version that was opened: accepted.
    let saved = try await source.write(
      Data("# Edited".utf8), to: notes, expectedModificationDate: read.modificationDate)
    #expect(try Data(contentsOf: notes) == Data("# Edited".utf8))
    #expect(saved != nil)

    // Someone else edits it: the next save from the stale buffer is refused.
    try Data("# Theirs".utf8).write(to: notes)
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: notes.path(percentEncoded: false))
    do {
      try await source.write(Data("# Mine".utf8), to: notes, expectedModificationDate: saved)
      Issue.record("expected a conflict")
    } catch {
      #expect(error.code == .conflict)
    }
    #expect(try Data(contentsOf: notes) == Data("# Theirs".utf8))

    let macOS = try #require(MacOSFolderEvents(folder: watched))
    defer { macOS.stop() }
    let watch = source.watch(root: root)
    let events = EventRecorder(watch.events)
    defer { events.cancel() }
    watch.setWatchedDirectories([URL(filePath: watched, directoryHint: .isDirectory)])
    try #require(await serveEventually(timeout: .seconds(30)) { host.isWatching.value }, "the host answered no watch")
    try scratch.makeFile("watched/new.txt", contents: "x")
    guard await macOS.reportChangeInTime() else { try MacOSFolderEvents.skip("the change in a watched folder") }
    let changed = await serveEventually(timeout: .seconds(12)) {
      events.events.value.contains { event in
        guard case .changed(let directories) = event else { return false }
        return directories.contains { $0.path(percentEncoded: false).hasPrefix(watched) }
      }
    }
    #expect(changed, "macOS told of the change, and in 12 s the viewer saw \(events.events.value)")
  }
}

/// A launcher that notes when the host has answered the viewer's watch request.
private nonisolated struct WatchedHost: Sendable {
  let isWatching = LockIsolated(false)
  let real: RemoteKageServeLauncher

  var launcher: RemoteKageServeLauncher {
    RemoteKageServeLauncher { [isWatching, real] in
      let channel = try real.launch()
      let (output, continuation) = AsyncStream.makeStream(of: RemoteKageServeChannel.Output.self)
      let watchID = LockIsolated<Int?>(nil)
      Task {
        var splitter = RemoteKageServeLineSplitter()
        for await piece in channel.output {
          if case .data(let chunk) = piece {
            let answered = splitter.append(chunk).compactMap {
              try? RemoteFileWire.decode(RemoteFileLineHeader.self, from: $0).id
            }
            if let id = watchID.value, answered.contains(id) { isWatching.setValue(true) }
          }
          continuation.yield(piece)
        }
        continuation.finish()
      }
      return RemoteKageServeChannel(
        output: output,
        write: { data in
          if let request = try? RemoteFileWire.decode(RemoteFileRequest.self, from: data), request.operation == .watch {
            watchID.setValue(request.id)
          }
          channel.write(data)
        },
        closeInput: channel.closeInput,
        terminate: channel.terminate
      )
    }
  }
}
