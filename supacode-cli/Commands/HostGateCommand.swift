import ArgumentParser
import Darwin
import Foundation

extension HostCommand {
  struct Gate: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Run one request from a paired device. This Mac's SSH server starts it.",
      shouldDisplay: false
    )

    @Option(name: .long, help: "The device's id.")
    var device: String?

    @Option(name: .long, help: "view or typing.")
    var access: String?

    @Option(name: .long, help: "The pairing window's id.")
    var pairing: String?

    func run() throws {
      signal(SIGPIPE, SIG_IGN)
      if let pairing {
        guard device == nil, access == nil, let window = UUID(uuidString: pairing) else {
          throw ValidationError("Not a pairing window.")
        }
        let gate = DevicePairingGate(
          window: window, paths: HostCommand.Device.paths, environment: ProcessInfo.processInfo.environment)
        Darwin.exit(gate.run())
      }
      guard let id = device.flatMap(UUID.init(uuidString:)), let access = access.flatMap(DeviceAccess.init(rawValue:))
      else {
        throw ValidationError("Not a device.")
      }
      let gate = DeviceGate(
        id: id, access: access, paths: HostCommand.Device.paths, environment: ProcessInfo.processInfo.environment)
      Darwin.exit(gate.run())
    }
  }
}

nonisolated enum DeviceGateFailure: LocalizedError {
  case zmxDidNotStart

  var errorDescription: String? { "Can't start zmx." }
}

nonisolated struct RunningKage {
  var socket: String
  var snapshot: String
}

nonisolated struct DeviceGate {
  nonisolated enum Exit {
    static let failed: Int32 = 1
    static let unavailable: Int32 = 69
    static let refused: Int32 = 77
  }

  private static let insteadOfANewShell = "/usr/bin/false"

  var id: UUID
  var access: DeviceAccess
  var paths: DevicePaths
  var environment: [String: String]

  func run() -> Int32 {
    let registry = DeviceRegistry(paths: paths)
    let name: String
    do {
      name = try registry.connect(id).name
    } catch DeviceRegistryProblem.unknownDevice {
      try? log(named: "unknown").refused(DeviceGateRefusal.unknownDevice.rawValue)
      let status = refuse(.unknownDevice)
      ProcessIdentity.sshServer(of: getpid()).map { ProcessIdentity.end([$0]) }
      return status
    } catch {
      let name = (try? registry.devices().first { $0.id == id }?.name) ?? "unknown"
      try? log(named: name).refused(DeviceGateRefusal.connectionNotRecorded.rawValue)
      let status = refuse(.connectionNotRecorded)
      ProcessIdentity.sshServer(of: getpid()).map { ProcessIdentity.end([$0]) }
      return status
    }
    defer { registry.disconnect(id) }
    let log = log(named: name)
    do {
      try log.connected()
      return try answer(log)
    } catch is DeviceGateLog.Problem {
      return fail("This Mac can't write the device log.", Exit.refused)
    } catch {
      return fail(error.localizedDescription, Exit.failed)
    }
  }

  private func log(named name: String) -> DeviceGateLog {
    let from = environment["SSH_CONNECTION"]?.split(separator: " ").first.map(String.init)
    return DeviceGateLog(url: paths.log, device: name, deviceID: id, access: access.rawValue, from: from)
  }

  private func answer(_ log: DeviceGateLog) throws -> Int32 {
    let request: DeviceGateRequest
    switch DeviceGateRequest.parse(environment["SSH_ORIGINAL_COMMAND"]) {
    case .success(let parsed): request = parsed
    case .failure(let refusal): return try refuse(refusal, log)
    }
    let action = request.action.rawValue
    guard access.covers(request.action.neededAccess) else { return try refuse(.needsTypingKey, log, action) }
    if let refusal = Self.terminalRefusal(request.action, isTerminal: isatty(STDIN_FILENO) != 0) {
      return try refuse(refusal, log, action)
    }
    if let status = try answerAboutItself(request, log, action) { return status }
    let kage: RunningKage
    let snapshot: DeviceGateSnapshot
    do {
      let more = request.action == .snapshot ? DeviceSubagents.question : [:]
      guard let running = try runningKage(asking: more) else { return try unavailable(.kageNotRunning, log, action) }
      kage = running
      snapshot = try DeviceGateSnapshot.decode(running.snapshot)
    } catch {
      return try unavailable(.kageUnreadable, log, action)
    }
    let plan: DeviceGatePlan
    switch DeviceGatePolicy.plan(for: request, access: access, snapshot: snapshot) {
    case .success(let allowed): plan = allowed
    case .failure(let refusal): return try refuse(refusal, log, action)
    }
    if let session = plan.session, !DeviceSessionWatch.isServed(sessionPath(session)) {
      return try refuse(.unknownTarget, log, action)
    }
    try log.action(action, target: request.target)
    do {
      let status = try carryOut(plan, kage: kage, log: log)
      if case .runKage = plan, status == Exit.unavailable { return try unavailable(.kageNotRunning, log, action) }
      if case .runKage = plan, status != 0 { try log.refused(DeviceGateRefusal.failed.rawValue, action: action) }
      return status
    } catch let refusal as DeviceGateRefusal {
      return try refuse(refusal, log, action)
    } catch let problem as DeviceGateLog.Problem {
      throw problem
    } catch {
      try log.refused(DeviceGateRefusal.failed.rawValue, action: action)
      return fail(error.localizedDescription, Exit.failed)
    }
  }

  private func changePush(_ change: DevicePushChange, _ log: DeviceGateLog, _ action: String) throws -> Int32 {
    try log.action(action)
    do {
      try DeviceRegistry(paths: paths).changePush(change, of: id)
      return 0
    } catch {
      try log.refused(DeviceGateRefusal.failed.rawValue, action: action)
      return fail(DeviceGateRefusal.failed.message, Exit.failed)
    }
  }

  /// What a device asks about itself needs neither Kage nor its snapshot.
  private func answerAboutItself(
    _ request: DeviceGateRequest, _ log: DeviceGateLog, _ action: String
  ) throws -> Int32? {
    switch request {
    case .push(let change): try changePush(change, log, action)
    case .forgetThisDevice: try forgetThisDevice(log, action)
    default: nil
    }
  }

  private func forgetThisDevice(_ log: DeviceGateLog, _ action: String) throws -> Int32 {
    try log.action(action)
    do {
      try DeviceSelfRemoval(registry: DeviceRegistry(paths: paths), id: id).run {
        try FileHandle.standardOutput.write(contentsOf: Data((DeviceSelfRemoval.answer + "\n").utf8))
      }
      return 0
    } catch {
      try log.refused(DeviceGateRefusal.failed.rawValue, action: action)
      return fail(DeviceGateRefusal.failed.message, Exit.failed)
    }
  }

  private static func terminalRefusal(_ action: DeviceGateAction, isTerminal: Bool) -> DeviceGateRefusal? {
    switch action {
    case .attach: isTerminal ? nil : .needsTerminal
    case .type, .say, .requests, .answer: isTerminal ? .malformed : nil
    default: nil
    }
  }

  func unavailable(_ refusal: DeviceGateRefusal, _ log: DeviceGateLog, _ action: String) throws -> Int32 {
    try log.refused(refusal.rawValue, action: action)
    return fail(refusal.message, Exit.unavailable)
  }

  private func carryOut(_ plan: DeviceGatePlan, kage: RunningKage, log: DeviceGateLog) throws -> Int32 {
    switch plan {
    case .printSnapshot:
      print(kage.snapshot)
      return 0
    case .watch(let session):
      var watch = try DeviceSessionWatch(
        socketPath: sessionPath(session), input: STDIN_FILENO, output: STDOUT_FILENO)
      watch.silence = silence
      watch.run()
      return 0
    case .chat(let session, let processID, let lastRow, reportsStart: false):
      return try chat(session, processID, lastRow, log: log)
    case .chat(let session, let processID, let lastRow, reportsStart: true):
      return try chatOfAStart(session, processID, lastRow, kage, log)
    case .serveNamedFiles(let session, let processID): return try serveNamedFiles(session, processID, log: log)
    case .serveFiles: return try serveFiles(json: kage.snapshot, log: log)
    case .attach(let session): return try attach(session)
    case .type(let session):
      var typing = try DeviceSessionTyping(
        socketPath: sessionPath(session), input: STDIN_FILENO, output: STDOUT_FILENO)
      typing.silence = silence
      typing.run()
      return 0
    case .fit(let session, let size):
      var fit = try DeviceSessionFit(socketPath: sessionPath(session), size)
      try fit.run()
      return 0
    case .say(let session, let processID): return try say(session, processID)
    case .claudeRequests(
      let session, let processID, let listsCommands, let listsChanges, let tellsReasons, let listsPlans,
      let listsApprovals):
      var requests = claudeRequests(session, processID: processID, kage: kage)
      (requests.listsCommands, requests.listsChanges) = (listsCommands, listsChanges)
      (requests.tellsReasons, requests.listsPlans) = (tellsReasons, listsPlans)
      requests.listsApprovals = listsApprovals
      return try list(requests, log)
    case .answerClaude(let session): return try answerClaude(session, kage, log)
    case .saveImage(let format):
      print(try DeviceImageInbox().save(format, from: .standardInput))
      return 0
    case .runKage(let arguments): return try runKage(arguments, socket: kage.socket)
    case .startClaude(let worktreeID, let tabID, let accountID):
      return try startClaude(worktreeID, tabID, accountID, kage, log)
    }
  }

  func runningKage(asking more: [String: String] = [:]) throws -> RunningKage? {
    guard let socket = try kageSocket() else { return nil }
    let request = try JSONSerialization.data(withJSONObject: more.merging(["query": "host-snapshot"]) { _, new in new })
    let response: Data
    do {
      response = try SocketClient.sendAndReceiveData(
        to: socket, data: request, readTimeoutSeconds: CommandTimeout.readTimeoutSeconds(20))
    } catch SocketClient.Error.connectionFailed {
      return nil
    }
    guard let reply = try? JSONSerialization.jsonObject(with: response) as? [String: Any],
      reply["ok"] as? Bool == true, let items = reply["data"] as? [[String: String]],
      let snapshot = items.first?["json"]
    else { throw SocketClient.Error.responseError("Kage sent no snapshot.") }
    return RunningKage(socket: socket, snapshot: snapshot)
  }

  private func kageSocket() throws -> String? {
    if let socket = environment["SUPACODE_SOCKET_PATH"], !socket.isEmpty {
      return SocketDiscovery.isAlive(socket) ? socket : nil
    }
    let sockets = try SocketDiscovery.listAll()
    guard sockets.count <= 1 else { throw SocketClient.Error.responseError("More than one Kage is running.") }
    return sockets.first
  }

  private func chat(
    _ session: String, _ processID: pid_t?, _ lastRow: DeviceChatLastRow?, log: DeviceGateLog
  ) throws -> Int32 {
    guard let claude = claude(in: session, reported: processID) else { throw DeviceGateRefusal.unknownTarget }
    let action = DeviceGateAction.chat.rawValue
    var chat = DeviceChat(
      isRunning: { claude.identity.isRunning }, lookup: ClaudeConversationLookup(claude), home: homePath,
      lastRow: lastRow, input: STDIN_FILENO, output: STDOUT_FILENO,
      refused: { try log.refused(DeviceGateRefusal.unknownTarget.rawValue, action: action) })
    chat.silence = silence
    switch try chat.run() {
    case .left, .ended: return 0
    case .malformed: throw DeviceGateRefusal.malformed
    }
  }

  private func say(_ session: String, _ processID: pid_t?) throws -> Int32 {
    let say = try DeviceSay(
      socketPath: sessionPath(session),
      findClaude: { claude(in: session, reported: processID) },
      turn: DeviceSayTurn(session, in: paths.folder), input: STDIN_FILENO, output: STDOUT_FILENO)
    say.silence = silence
    switch try say.run() {
    case .left, .ended: return 0
    case .malformed: throw DeviceGateRefusal.malformed
    }
  }

  private func list(_ requests: HostGateClaudeRequests, _ log: DeviceGateLog) throws -> Int32 {
    do {
      try requests.serveList()
      return 0
    } catch DeviceGateRefusal.kageNotRunning {
      return try unavailable(.kageNotRunning, log, DeviceGateAction.requests.rawValue)
    }
  }

  private func answerClaude(_ session: String, _ kage: RunningKage, _ log: DeviceGateLog) throws -> Int32 {
    let reply = try claudeRequests(session, processID: nil, kage: kage).takeAnswer()
    if reply != .sent { try log.refused(reply.rawValue, action: DeviceGateAction.answer.rawValue) }
    return 0
  }

  private func claudeRequests(_ session: String, processID: pid_t?, kage: RunningKage) -> HostGateClaudeRequests {
    HostGateClaudeRequests(
      session: session, kage: { ClaudeRequestSocket.ask($0, at: kage.socket, $1, timeoutSeconds: 5) },
      claude: ClaudeStateWatch { claude(in: session, reported: processID) }, silence: silence)
  }

  func claude(in session: String, reported processID: pid_t?) -> ClaudeProcess? {
    ClaudeProcess.running(in: session, reported: processID, socket: sessionPath(session), home: paths.home)
  }

  private func serveFiles(json: String, log: DeviceGateLog) throws -> Int32 {
    let files = DeviceGateFiles(
      projectRoots: try DeviceGateSnapshot.decode(json).projectRoots,
      homes: [paths.home.path(percentEncoded: false)] + [NSHomeDirectoryForUser(NSUserName())].compactMap { $0 },
      handler: RemoteFileRequestHandler(kageVersion: nil)
    )
    var lines = DeviceRequestLines(
      input: STDIN_FILENO, longest: DeviceNamedFilesRequest.longestLine, silence: silence)
    while let line = try lines.next() {
      guard let request = try? RemoteFileWire.decode(RemoteFileRequest.self, from: line) else {
        try log.refused(DeviceGateRefusal.malformed.rawValue, action: DeviceGateAction.files.rawValue)
        return Exit.refused
      }
      let answer = files.answer(request)
      let action = "files " + request.operation.rawValue
      if answer.isAllowed {
        try log.action(action, target: request.path)
      } else {
        try log.refused(DeviceGateRefusal.unknownTarget.rawValue, action: action)
      }
      try FileHandle.standardOutput.write(contentsOf: answer.line + Data("\n".utf8))
    }
    return 0
  }

  /// What a gate that waits asks whether its device is still there.
  var silence: DeviceConnectionSilence { DeviceConnectionSilence(environment: environment) }

  private func attach(_ session: String) throws -> Int32 {
    let zmx = try kageResource("zmx/zmx")
    let words = [zmx, "attach", session, Self.insteadOfANewShell]
    var arguments: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
    signal(SIGPIPE, SIG_DFL)
    setenv("ZMX_NO_DETACH_KEY", "1", 1)
    execv(zmx, &arguments)
    throw DeviceGateFailure.zmxDidNotStart
  }

  private func runKage(_ arguments: [String], socket: String) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(filePath: try kageResource("bin/supacode"))
    process.arguments = arguments
    process.environment = environment.merging(
      [KageSocketChoice.socketPathVariable: socket, KageSocketChoice.pathOnlyVariable: "1"]
    ) { _, kage in kage }
    process.standardInput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
  }

  private func kageResource(_ path: String) throws -> String {
    guard let cli = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
      throw DeviceRegistryProblem.unsafeCLIPath
    }
    return cli.deletingLastPathComponent().deletingLastPathComponent().appending(path: path).path(percentEncoded: false)
  }

  func sessionPath(_ session: String) -> String { sessionFolder + "/" + session }

  private var sessionFolder: String {
    if let folder = environment["ZMX_DIR"], !folder.isEmpty { return folder }
    if let folder = environment["XDG_RUNTIME_DIR"], !folder.isEmpty { return trimmed(folder) + "/zmx" }
    if let folder = environment["TMPDIR"], !folder.isEmpty { return trimmed(folder) + "/zmx-\(getuid())" }
    return "/tmp/zmx-\(getuid())"
  }

  private func trimmed(_ folder: String) -> String {
    var folder = folder
    while folder.hasSuffix("/") { folder.removeLast() }
    return folder
  }

  func refuse(_ refusal: DeviceGateRefusal, _ log: DeviceGateLog, _ action: String? = nil) throws -> Int32 {
    try log.refused(refusal.rawValue, action: action)
    return refuse(refusal)
  }

  private func refuse(_ refusal: DeviceGateRefusal) -> Int32 { fail(refusal.message, Exit.refused) }

  func fail(_ message: String, _ status: Int32) -> Int32 {
    try? FileHandle.standardError.write(contentsOf: Data((message + "\n").utf8))
    return status
  }
}
