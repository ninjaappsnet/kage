import Darwin
import Foundation

nonisolated extension DeviceGate {
  func serveNamedFiles(_ session: String, _ processID: pid_t?, log: DeviceGateLog) throws -> Int32 {
    guard claude(in: session, reported: processID) != nil else { throw DeviceGateRefusal.unknownTarget }
    var lines = DeviceRequestLines(
      input: STDIN_FILENO, longest: DeviceNamedFilesRequest.longestLine, silence: silence)
    var played: Set<String> = []
    while let line = try lines.next() {
      guard let request = try? RemoteFileWire.decode(DeviceNamedFilesRequest.self, from: line) else {
        throw DeviceGateRefusal.malformed
      }
      try FileHandle.standardOutput.write(contentsOf: answer(request, session, log, &played) + Data("\n".utf8))
    }
    return 0
  }

  /// The folder "~/" stands for, the same in what the chat is sent and in what a request may open.
  var homePath: String { paths.home.path(percentEncoded: false).withoutLastSlash }

  /// A video comes in hundreds of pieces: its playing is logged where it begins, not for every piece.
  private func answer(
    _ request: DeviceNamedFilesRequest, _ session: String, _ log: DeviceGateLog, _ played: inout Set<String>
  ) throws -> Data {
    let action = DeviceGateAction.named.rawValue + " " + request.operation.rawValue
    if request.operation == .hello {
      try log.action(action)
      return DeviceNamedFiles.greeting(request.id).line
    }
    do {
      let answer = try namedFiles(session).answer(request)
      if answer.isAllowed {
        let target = [request.named, request.below].compactMap { $0 }.joined(separator: "/")
        let goesOn = request.offset != nil && request.version != nil && played.contains(target)
        if !goesOn { try log.action(action, target: target) }
        if request.offset != nil { played.insert(target) }
      } else {
        try log.refused(DeviceGateRefusal.unknownTarget.rawValue, action: action)
      }
      return answer.line
    } catch let refusal as DeviceGateRefusal {
      try log.refused(refusal.rawValue, action: action)
      return RemoteFileRequestHandler.failure(
        request.id, RemoteFileError(code: .permission, message: refusal.message))
    }
  }

  /// Everything an answer depends on is looked up for that answer: the tab, its Claude, the conversation, the
  /// projects and the closed places.
  private func namedFiles(_ session: String) throws -> DeviceNamedFiles {
    let snapshot = try currentSnapshot()
    guard
      case .success(.serveNamedFiles(_, let processID)) = DeviceGatePolicy.plan(
        for: .named(session: session), access: access, snapshot: snapshot),
      let claude = claude(in: session, reported: processID), let sessionID = claude.sessionID
    else { throw DeviceGateRefusal.unknownTarget }
    let file: ClaudeConversationFile?
    switch ClaudeConversationFolder(projects: claude.folder + "/projects").conversation(sessionID) {
    case .file(let found): file = found
    case .none: file = nil
    case .refused: throw DeviceGateRefusal.unknownTarget
    }
    let homes = [homePath] + [NSHomeDirectoryForUser(NSUserName())].compactMap { $0 }
    let running = ClaudeFolders.running(reported: snapshot.claudeProcesses)
    let accounts = homes.flatMap { ClaudeFolders.accounts(home: $0, environment: environment, running: running) }
    return DeviceNamedFiles(
      conversation: ClaudeOpenConversation(session: sessionID, file: file),
      projects: DeviceGateFiles(
        projectRoots: snapshot.projectRoots, homes: homes, handler: RemoteFileRequestHandler(kageVersion: nil)),
      places: .onThisMac(
        homes: homes, accountFolders: [claude.folder] + accounts,
        temporaryFolders: ClaudeFolders.temporary(of: running)),
      home: homePath)
  }

  private func currentSnapshot() throws(DeviceGateRefusal) -> DeviceGateSnapshot {
    let kage: RunningKage?
    do { kage = try runningKage() } catch { throw .kageUnreadable }
    guard let kage else { throw .kageNotRunning }
    guard let snapshot = try? DeviceGateSnapshot.decode(kage.snapshot) else { throw .kageUnreadable }
    return snapshot
  }
}

nonisolated struct DeviceRequestLines {
  var input: Int32
  var longest: Int
  var silence: DeviceConnectionSilence
  private var buffer = Data()

  init(input: Int32, longest: Int, silence: DeviceConnectionSilence) {
    self.input = input
    self.longest = longest
    self.silence = silence
  }

  mutating func next() throws(DeviceGateRefusal) -> Data? {
    while true {
      if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
        let line = Data(buffer[..<newline])
        buffer = Data(buffer[(newline + 1)...])
        guard line.count <= longest else { throw .malformed }
        return line
      }
      guard buffer.count <= longest else { throw .malformed }
      var polled = [pollfd(fd: input, events: Int16(POLLIN), revents: 0)]
      guard let ready = silence.poll(&polled, device: 0, upTo: -1) else { return nil }
      guard ready > 0 else { continue }
      var chunk = [UInt8](repeating: 0, count: longest)
      let count = read(input, &chunk, chunk.count)
      if count < 0, errno == EINTR { continue }
      guard count > 0 else {
        defer { buffer = Data() }
        return buffer.isEmpty ? nil : buffer
      }
      buffer += chunk.prefix(count)
    }
  }
}

nonisolated extension String {
  fileprivate var withoutLastSlash: String { count > 1 && hasSuffix("/") ? String(dropLast()) : self }
}
