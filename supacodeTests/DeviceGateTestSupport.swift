import ConcurrencyExtras
import CryptoKit
import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated struct DeviceGateRun: Sendable {
  var status: Int32
  var output: String
  var error: String
}

@MainActor
final class DeviceGateHost {
  nonisolated static let worktreeID = "/tmp/kage device/project/"
  nonisolated static let encodedWorktreeID = "%2Ftmp%2Fkage%20device%2Fproject%2F"
  nonisolated static let otherWorktreeID = "/tmp/kage device/other/"
  nonisolated static let encodedOtherWorktreeID = "%2Ftmp%2Fkage%20device%2Fother%2F"
  nonisolated static let tabID = "0B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A11"
  nonisolated static let newTabID = "77777777-52B5-4B52-9E57-0E6D6A2B9A11"
  nonisolated static let notificationID = "1B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A22"
  nonisolated static let session = "supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33"
  nonisolated static let unlistedSession = "supa-3b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a44"
  nonisolated static let secondTabID = "4B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A55"
  nonisolated static let stoppedSession = "supa-5b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a66"

  nonisolated let root: URL
  nonisolated let queries = LockIsolated<[[String: String]]>([])
  /// What each question for the snapshot said besides.
  nonisolated let snapshotQuestions = LockIsolated<[[String: String]]>([])
  nonisolated let commands = LockIsolated<[URL]>([])
  nonisolated let sessionProcesses = LockIsolated<[ProcessIdentity]>([])
  nonisolated let answersSnapshot = LockIsolated(true)
  nonisolated let acceptsCommands = LockIsolated(true)
  nonisolated let listed: LockIsolated<HostSnapshot>
  nonisolated let beforeSnapshot = LockIsolated<(@Sendable () async -> Void)?>(nil)
  nonisolated let replies = LockIsolated<[String: [String: String]]>([:])
  nonisolated let refusals = LockIsolated<[String: String]>([:])
  /// Queries this Kage takes and hangs up on without an answer.
  nonisolated let breaksOff = LockIsolated<Set<String>>([])
  /// The account a new tab of each worktree gets, as the snapshot of a Kage that can start Claude for a device says it.
  nonisolated let newTabAccounts = LockIsolated<[String: String]>([:])
  /// Queries whose next answer gets lost: this Kage does what they ask, and whoever asked hears nothing of it.
  nonisolated let losesNextAnswer = LockIsolated<Set<String>>([])
  private let server: TestKageServer
  private(set) var sessionGuards: [SessionGuard] = []
  /// Answers what is asked about Claude's requests, in place of ``replies``, on the main actor, where they are kept.
  var claudeRequests: ClaudeRequests? {
    didSet {
      let keepsThem = claudeRequests != nil
      keepsClaudeRequests.setValue(keepsThem)
    }
  }
  nonisolated private let keepsClaudeRequests = LockIsolated(false)
  var claudeChange: ClaudeChangeSample?
  var claudeWaits: ClaudeWaits?
  var claudePlans: ClaudePlanApprovalAccess.Read?

  nonisolated let socketName: String

  init(projectFolder: String = "project", projectPath: String? = nil, socketName: String = "pid-1") throws {
    self.socketName = socketName
    root = URL(filePath: "/tmp/kg-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    for name in ["h", "z", "k", "project"] {
      try FileManager.default.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true)
    }
    let socket = root.appending(path: socketName).path(percentEncoded: false)
    server = try TestKageServer(path: socket)
    let project = projectPath ?? root.appending(path: projectFolder).path(percentEncoded: false)
    listed = LockIsolated(Self.snapshot(project: project))
    server.start { [weak self] message in
      guard let self else { return Self.hangUp(on: message) }
      take(message)
    }
  }

  nonisolated deinit {}

  func shutdown() {
    sessionGuards.forEach { $0.stop() }
    for process in sessionProcesses.value where process.isRunning {
      kill(process.pid, SIGKILL)
    }
    server.stop()
    try? FileManager.default.removeItem(at: root)
  }

  nonisolated private static func hangUp(on message: AgentHookSocketServer.Message) {
    switch message {
    case .command(_, let client), .query(_, _, let client): close(client)
    }
  }

  nonisolated private func take(_ message: AgentHookSocketServer.Message) {
    switch message {
    case .command(let url, let client):
      commands.withValue { $0.append(url) }
      let accepts = acceptsCommands.value
      AgentHookSocketServer.sendCommandResponse(
        clientFD: client, ok: accepts, error: accepts ? nil : "Refused by the test.")
    case .query("host-snapshot", let params, let client):
      snapshotQuestions.withValue { $0.append(params) }
      guard let before = beforeSnapshot.value else { return sendSnapshot(to: client) }
      Task {
        await before()
        sendSnapshot(to: client)
      }
    case .query(let resource, let params, let client):
      queries.withValue { $0.append(params.merging(["resource": resource]) { _, new in new }) }
      if losesNextAnswer.withValue({ $0.remove(resource) }) != nil { Darwin.shutdown(client, SHUT_WR) }
      guard keepsClaudeRequests.value else { return reply(to: resource, client) }
      Task { @MainActor in answer(resource, params, client) }
    }
  }

  nonisolated private func sendSnapshot(to client: Int32) {
    let json = Self.json(listed.value, newTabAccounts: newTabAccounts.value)
    AgentHookSocketServer.sendQueryResponse(clientFD: client, data: answersSnapshot.value ? [["json": json]] : [])
  }

  private func answer(_ resource: String, _ params: [String: String], _ client: Int32) {
    guard let requests = claudeRequests, let query = ClaudeRequestQuery(rawValue: resource) else {
      return reply(to: resource, client)
    }
    ClaudeRequestRuntime.respond(
      query, params: params, clientFD: client, requests: requests, waits: claudeWaits ?? .shared,
      changes: claudeChange?.read ?? ClaudeChangeAccess.live, plans: claudePlans ?? ClaudePlanApprovalAccess.live,
      ownsTab: { _ in true },
      project: { [weak self] _ in self?.claudeChange?.made.project })
  }

  nonisolated private func reply(to resource: String, _ client: Int32) {
    if breaksOff.value.contains(resource) {
      close(client)
      return
    }
    if let refusal = refusals.value[resource] {
      return AgentHookSocketServer.sendCommandResponse(clientFD: client, ok: false, error: refusal)
    }
    AgentHookSocketServer.sendQueryResponse(clientFD: client, data: replies.value[resource].map { [$0] } ?? [])
  }

  nonisolated var paths: DevicePaths { DevicePaths(home: root.appending(path: "h", directoryHint: .isDirectory)) }

  nonisolated var environment: [String: String] {
    [
      "HOME": paths.home.path(percentEncoded: false),
      "SUPACODE_SOCKET_PATH": root.appending(path: socketName).path(percentEncoded: false),
      "KAGE_SOCKET_DIRECTORY": root.appending(path: "k").path(percentEncoded: false),
      "ZMX_DIR": root.appending(path: "z").path(percentEncoded: false),
      "SSH_CONNECTION": "100.64.0.9 50000 100.64.0.1 22",
    ]
  }

  nonisolated private static func json(_ snapshot: HostSnapshot, newTabAccounts: [String: String]) -> String {
    let json = (try? HostSnapshotBuilder.encodeJSON(snapshot)) ?? ""
    guard !newTabAccounts.isEmpty,
      var whole = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
      let repositories = whole["repositories"] as? [[String: Any]]
    else { return json }
    whole["repositories"] = repositories.map { repository in
      let worktrees = (repository["worktrees"] as? [[String: Any]] ?? []).map { worktree in
        guard let account = (worktree["id"] as? String).flatMap({ newTabAccounts[$0] }) else { return worktree }
        return worktree.merging(["newTabClaudeAccountID": account]) { _, new in new }
      }
      return repository.merging(["worktrees": worktrees]) { _, new in new }
    }
    return (try? JSONSerialization.data(withJSONObject: whole)).flatMap { String(data: $0, encoding: .utf8) } ?? json
  }

  nonisolated static func snapshot(project: String) -> HostSnapshot {
    HostSnapshot(
      schemaVersion: 1, kageVersion: "0", machineName: "test", workspaces: [],
      repositories: [
        HostSnapshot.Repository(
          id: "repo", name: "repo", rootPath: project, isGitRepository: true,
          worktrees: [
            HostSnapshot.Worktree(
              id: worktreeID, name: "main", path: project, isMain: true, isPinned: false,
              tabs: [
                HostSnapshot.Tab(
                  id: tabID, title: "tab", isFocused: true, surfaceID: tabID, zmxSession: session, agents: []),
                HostSnapshot.Tab(
                  id: secondTabID, title: "second", isFocused: false, surfaceID: secondTabID,
                  zmxSession: stoppedSession, agents: []),
              ],
              notifications: [
                HostSnapshot.Notification(id: notificationID, title: "t", body: "b", createdAt: 0, isRead: false)
              ],
              pullRequest: HostSnapshot.PullRequest(
                number: 1, numberSigil: "#", title: "t", state: "OPEN", isDraft: false, url: "https://example.com")),
            HostSnapshot.Worktree(
              id: otherWorktreeID, name: "other", path: project, isMain: false, isPinned: false, tabs: []),
          ])
      ],
      claudeAccounts: [
        HostSnapshot.ClaudeAccountInfo(id: "work", name: "Work", menuTitle: "Work", isDefault: true)
      ])
  }

  @discardableResult
  nonisolated func addDevice(name: String = "Test Phone") throws -> PairedDevice {
    try DeviceRegistry(paths: paths).add(
      name: name, viewKey: Self.makeKey(), typingKey: Self.makeKey(), cliPath: "/opt/kage", id: UUID())
  }

  nonisolated static func makeKey() throws -> DeviceKey {
    let fields = [
      Data(DeviceKey.type.utf8), Data("nistp256".utf8), P256.Signing.PrivateKey().publicKey.x963Representation,
    ]
    let blob = fields.reduce(Data()) { blob, field in
      blob + withUnsafeBytes(of: UInt32(field.count).bigEndian) { Data($0) } + field
    }
    return try #require(DeviceKey(DeviceKey.type + " " + blob.base64EncodedString()))
  }

  func gate(
    _ command: String?, as device: PairedDevice, _ access: DeviceAccess, input: Data = Data(),
    extra: [String: String] = [:]
  ) async throws -> DeviceGateRun {
    try await gate(command, deviceID: device.id, access, input: input, extra: extra)
  }

  func gate(
    _ command: String?, deviceID: UUID, _ access: DeviceAccess, input: Data = Data(), extra: [String: String] = [:]
  ) async throws -> DeviceGateRun {
    var extra = extra
    if let command { extra["SSH_ORIGINAL_COMMAND"] = command }
    return try await kage(
      ["host", "gate", "--device", deviceID.uuidString, "--access", access.rawValue], input: input, extra: extra)
  }

  func kage(_ arguments: [String], input: Data = Data(), extra: [String: String] = [:]) async throws -> DeviceGateRun {
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    return try await run(cli, arguments, input: input, extra: extra)
  }

  func run(
    _ executable: URL, _ arguments: [String], input: Data = Data(), extra: [String: String] = [:]
  ) async throws -> DeviceGateRun {
    let folder = root.appending(path: "run-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let files = ["in", "out", "err"].map { folder.appending(path: $0) }
    try input.write(to: files[0])
    try Data().write(to: files[1])
    try Data().write(to: files[2])
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = processEnvironment(extra)
    process.standardInput = try FileHandle(forReadingFrom: files[0])
    process.standardOutput = try FileHandle(forWritingTo: files[1])
    process.standardError = try FileHandle(forWritingTo: files[2])
    try await process.runToExit()
    return DeviceGateRun(
      status: process.terminationStatus, output: try String(contentsOf: files[1], encoding: .utf8),
      error: try String(contentsOf: files[2], encoding: .utf8))
  }

  nonisolated func processEnvironment(_ extra: [String: String] = [:]) -> [String: String] {
    let base = ProcessInfo.processInfo.environment.filter { name, _ in
      !["ZMX", "SUPACODE", "SSH_", "XDG_"].contains { name.hasPrefix($0) }
    }
    return base.merging(environment) { _, new in new }.merging(extra) { _, new in new }
  }

  func zmx(_ arguments: String...) async throws -> DeviceGateRun {
    let zmx = try #require(Bundle.main.resourceURL?.appending(path: "zmx/zmx"))
    return try await run(zmx, arguments)
  }

  /// Starts a raw program that writes every byte it is given to the file it returns.
  func startKeyRecorder(readingOnceThereIs start: URL? = nil) async throws -> URL {
    let keys = root.appending(path: "keys")
    let program = root.appending(path: "program.sh")
    let wait = start.map { "while [ ! -e '\($0.path(percentEncoded: false))' ]; do /bin/sleep 0.05; done; " } ?? ""
    let script = "stty raw -echo; printf 'PROGRAM-%s' READY; \(wait)cat >'\(keys.path(percentEncoded: false))'\n"
    try Data(script.utf8).write(to: program)
    try await startSession(running: "sh", program.path(percentEncoded: false))
    try #require(try await eventually { try await screen().contains("PROGRAM-READY") })
    return keys
  }

  func received(_ typed: String, in keys: URL) async throws -> Bool { try await received(Data(typed.utf8), in: keys) }

  func received(_ typed: Data, in keys: URL) async throws -> Bool {
    try await eventually { (FileManager.default.contents(atPath: keys.path(percentEncoded: false)) ?? Data()) == typed }
  }

  func openGate(
    _ command: String, as device: PairedDevice, _ access: DeviceAccess, lifetime: Double = 60
  ) throws -> DeviceGateStream {
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    return try DeviceGateStream(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", access.rawValue],
      environment: processEnvironment(["SSH_ORIGINAL_COMMAND": command]), lifetime: lifetime)
  }

  func openOnTheMac(_ window: TerminalWindow) throws -> DeviceGateTerminal {
    let zmx = try #require(Bundle.main.resourceURL?.appending(path: "zmx/zmx"))
    return try DeviceGateTerminal(
      zmx, ["attach", DeviceGateHost.session], window: window, environment: processEnvironment())
  }

  func startSession(_ name: String = DeviceGateHost.session, running program: String...) async throws {
    let zmx = try #require(Bundle.main.resourceURL?.appending(path: "zmx/zmx"))
    sessionGuards.append(try SessionGuard(zmx: zmx, session: name, environment: processEnvironment()))
    let started = try await run(zmx, ["run", name, "-d"] + (program.isEmpty ? ["cat"] : program))
    try #require(started.status == 0, "\(started)")
    let shell = try #require(try await shellProcess(name))
    let parent = try await run(URL(filePath: "/bin/ps"), ["-o", "ppid=", "-p", String(shell)]).output
    let processes = [shell, pid_t(parent.trimmingCharacters(in: .whitespacesAndNewlines))].compactMap {
      $0.flatMap(ProcessIdentity.of)
    }
    sessionProcesses.withValue { $0.append(contentsOf: processes) }
  }

  /// Starts a raw program that prints without end and writes every byte it is given to `keys`.
  func startFlood() async throws -> (keys: URL, printed: URL) {
    let (keys, printed) = (root.appending(path: "keys"), root.appending(path: "printed"))
    let (flood, program) = (root.appending(path: "flood"), root.appending(path: "program.sh"))
    let line = Data("a line of the flood the session prints while a device types\r\n".utf8)
    try Data(repeatElement(line, count: (1 << 20) / line.count).joined()).write(to: flood)
    let script = """
      cd '\(root.path(percentEncoded: false))' && stty raw -echo || exit 1
      while cat flood && printf . >>printed; do :; done &
      cat >keys
      """
    try Data((script + "\n").utf8).write(to: program)
    try await startSession(running: "sh", program.path(percentEncoded: false))
    return (keys, printed)
  }

  func stopSession(_ name: String = DeviceGateHost.session) async {
    _ = try? await zmx("kill", name)
  }

  func screen(_ name: String = DeviceGateHost.session) async throws -> String {
    try await zmx("history", name, "--screen").output
  }

  func shellProcess(_ name: String) async throws -> pid_t? {
    let list = try await zmx("list").output
    let line = try #require(list.split(separator: "\n").first { $0.contains(name) })
    return line.split(whereSeparator: \.isWhitespace).first { $0.hasPrefix("pid=") }.flatMap { pid_t($0.dropFirst(4)) }
  }

  func sessionExists(_ name: String) async throws -> Bool {
    let socket = root.appending(path: "z/" + name).path(percentEncoded: false)
    let list = try await zmx("list").output
    return list.contains(name) || FileManager.default.fileExists(atPath: socket)
  }

  func terminalSize(_ name: String = DeviceGateHost.session) async throws -> String {
    let pid = try #require(try await shellProcess(name))
    let tty = try await run(URL(filePath: "/bin/ps"), ["-o", "tty=", "-p", String(pid)]).output
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return try await run(URL(filePath: "/bin/stty"), ["-f", "/dev/" + tty, "size"]).output
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  func eventually(_ holds: () async throws -> Bool) async throws -> Bool {
    for _ in 0..<150 {
      if try await holds() { return true }
      _ = try await run(URL(filePath: "/bin/sleep"), ["0.05"])
    }
    return false
  }

  nonisolated func logText() throws -> String {
    try String(contentsOf: paths.log, encoding: .utf8)
  }

  nonisolated func logEntries() throws -> [DeviceGateLog.Entry] {
    try logText().split(separator: "\n").map {
      try JSONDecoder().decode(DeviceGateLog.Entry.self, from: Data($0.utf8))
    }
  }
}

nonisolated final class DeviceGateStream: Sendable {
  struct Exit: Sendable {
    var status: Int32
    var instant: ContinuousClock.Instant
  }

  private let process: LockIsolated<Process>
  private let input = Pipe()
  private let chunks: AsyncStream<Data>
  private let exits: AsyncStream<Exit>
  private let received = LockIsolated(Data())
  private let errors: URL

  init(_ executable: URL, _ arguments: [String], environment: [String: String], lifetime: Double = 60) throws {
    let process = Process()
    let output = Pipe()
    let (chunks, chunk) = AsyncStream<Data>.makeStream()
    let (exits, exit) = AsyncStream<Exit>.makeStream()
    self.chunks = chunks
    self.exits = exits
    self.process = LockIsolated(process)
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    process.standardInput = input
    process.standardOutput = output
    errors = FileManager.default.temporaryDirectory.appending(path: "gate-errors-\(UUID().uuidString)")
    try Data().write(to: errors)
    process.standardError = try FileHandle(forWritingTo: errors)
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    process.terminationHandler = {
      exit.yield(Exit(status: $0.terminationStatus, instant: .now))
      exit.finish()
    }
    output.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      guard !data.isEmpty else {
        handle.readabilityHandler = nil
        chunk.finish()
        return
      }
      chunk.yield(data)
    }
    try process.run()
    DispatchQueue.global().asyncAfter(deadline: .now() + lifetime) { [process = self.process] in
      process.withValue { if $0.isRunning { $0.terminate() } }
    }
  }

  func send(_ data: Data) throws { try input.fileHandleForWriting.write(contentsOf: data) }

  func closeInput() throws { try input.fileHandleForWriting.close() }

  func waits(for text: String) async -> Bool { await waits { holds(text) } }

  func waits(until isTrue: () -> Bool) async -> Bool {
    if isTrue() { return true }
    for await data in chunks {
      received.withValue { $0.append(data) }
      if isTrue() { return true }
    }
    return false
  }

  func holds(_ text: String) -> Bool { received.value.range(of: Data(text.utf8)) != nil }

  var bytes: Data { received.value }

  var errorText: String { (try? String(contentsOf: errors, encoding: .utf8)) ?? "" }

  deinit { try? FileManager.default.removeItem(at: errors) }

  var processID: pid_t { process.value.processIdentifier }

  func exit() async -> Exit? {
    for await exit in exits { return exit }
    return nil
  }

  func exitStatus() async -> Int32? { await exit()?.status }

  func stop() { process.withValue { if $0.isRunning { $0.terminate() } } }

  var isRunning: Bool { process.withValue { $0.isRunning } }
}

nonisolated final class RecordingZmxServer: Sendable {
  let tags = LockIsolated<[UInt8]>([])
  let messages = LockIsolated<[ZmxMessage]>([])
  let wasReached = LockIsolated(false)
  private let listener: Int32
  private let finished = DispatchSemaphore(value: 0)

  init(path: String, printing printed: Data = Data()) throws {
    listener = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = path.utf8CString
    try #require(bytes.count <= MemoryLayout.size(ofValue: address.sun_path))
    withUnsafeMutableBytes(of: &address.sun_path) { target in bytes.withUnsafeBytes { target.copyMemory(from: $0) } }
    let length = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bound = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) }
    }
    try #require(bound == 0 && listen(listener, 1) == 0)
    let listener = listener
    let tags = tags
    let messages = messages
    let finished = finished
    let wasReached = wasReached
    Thread.detachNewThread {
      defer { finished.signal() }
      let client = accept(listener, nil, nil)
      guard client >= 0 else { return }
      var noSignal: Int32 = 1
      setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
      wasReached.setValue(true)
      defer { close(client) }
      var unsent = printed[...]
      while !unsent.isEmpty {
        let count = unsent.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
        guard count > 0 else { return }
        unsent = unsent.dropFirst(count)
      }
      var buffer = Data()
      var chunk = [UInt8](repeating: 0, count: 1 << 16)
      while true {
        let count = chunk.withUnsafeMutableBytes { Darwin.read(client, $0.baseAddress, $0.count) }
        guard count > 0 else { return }
        buffer.append(contentsOf: chunk.prefix(count))
        while let message = ZmxMessage.next(&buffer) {
          tags.withValue { $0.append(message.tag) }
          messages.withValue { $0.append(message) }
          let reply: ZmxMessage? =
            switch message.tag {
            case ZmxMessage.Tag.info: ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data(count: 12))
            case ZmxMessage.Tag.capture: ZmxMessage(tag: ZmxMessage.Tag.capture, payload: Data("SCREEN".utf8))
            default: nil
            }
          if let reply {
            let data = reply.encoded()
            _ = data.withUnsafeBytes { Darwin.write(client, $0.baseAddress, $0.count) }
          }
        }
      }
    }
  }

  func waitUntilClientLeaves() -> Bool { finished.wait(timeout: .now() + 10) == .success }

  deinit { close(listener) }
}

nonisolated struct TerminalWindow: Equatable, CustomStringConvertible {
  var rows: UInt16
  var columns: UInt16

  var description: String { "\(rows) \(columns)" }
}

nonisolated final class DeviceGateTerminal: Sendable {
  private let process: LockIsolated<Process>
  private let keyboard: FileHandle
  private let chunks: AsyncStream<Data>
  private let exits: AsyncStream<Int32>
  private let received = LockIsolated(Data())

  init(
    _ executable: URL, _ arguments: [String], window: TerminalWindow, environment: [String: String],
    lifetime: Double = 120
  ) throws {
    var primary: Int32 = -1
    var replica: Int32 = -1
    var size = winsize(ws_row: window.rows, ws_col: window.columns, ws_xpixel: 0, ws_ypixel: 0)
    try #require(openpty(&primary, &replica, nil, nil, &size) == 0)
    keyboard = FileHandle(fileDescriptor: primary, closeOnDealloc: true)
    let terminal = FileHandle(fileDescriptor: replica, closeOnDealloc: true)
    let (chunks, chunk) = AsyncStream<Data>.makeStream()
    self.chunks = chunks
    let process = Process()
    self.process = LockIsolated(process)
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    process.standardInput = terminal
    process.standardOutput = terminal
    process.standardError = terminal
    let (exits, exit) = AsyncStream<Int32>.makeStream()
    self.exits = exits
    process.terminationHandler = {
      exit.yield($0.terminationStatus)
      exit.finish()
    }
    keyboard.readabilityHandler = { handle in
      var bytes = [UInt8](repeating: 0, count: 1 << 16)
      let count = Darwin.read(handle.fileDescriptor, &bytes, bytes.count)
      guard count > 0 else {
        handle.readabilityHandler = nil
        chunk.finish()
        return
      }
      chunk.yield(Data(bytes.prefix(count)))
    }
    try process.run()
    try terminal.close()
    DispatchQueue.global().asyncAfter(deadline: .now() + lifetime) { [process = self.process] in
      process.withValue { if $0.isRunning { $0.terminate() } }
    }
  }

  func send(_ text: String) throws { try keyboard.write(contentsOf: Data(text.utf8)) }

  func waits(for text: String) async -> Bool {
    if holds(text) { return true }
    for await data in chunks {
      received.withValue { $0.append(data) }
      if holds(text) { return true }
    }
    return false
  }

  func exitStatus() async -> Int32? {
    for await status in exits { return status }
    return nil
  }

  private func holds(_ text: String) -> Bool { received.value.range(of: Data(text.utf8)) != nil }

  func stop() { process.withValue { if $0.isRunning { $0.terminate() } } }
}
