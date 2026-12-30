import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated enum ClaudeQuestionSamples {
  static let tab = UUID(uuidString: "2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A33")!
  static let otherTab = UUID(uuidString: "5B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A66")!

  static let colour = #"""
    {"question":"Which colour?","header":"Colour","multiSelect":false,"options":[\#
    {"label":"Red","description":"Like a post box"},{"label":"Blue","description":"Like the sea"}]}
    """#
  static let fruit = #"""
    {"question":"Which fruit?","header":"Fruit","multiSelect":true,"options":[\#
    {"label":"Apple","description":"Sour"},{"label":"Pear","description":"Sweet"},\#
    {"label":"Plum","description":"Both"}]}
    """#

  static func input(_ questions: String...) -> Data {
    Data("{\"questions\":[\(questions.joined(separator: ","))]}".utf8)
  }
}

@MainActor
final class FakeHookConnection {
  var isThere = true
  private(set) var answers: [ClaudeRequestAnswer] = []
  private(set) var wasClosed = false

  nonisolated deinit {}

  var connection: ClaudeHookConnection {
    ClaudeHookConnection(
      isThere: { self.isThere }, answer: { self.answers.append($0) }, close: { self.wasClosed = true })
  }
}

nonisolated extension ClaudeRequestAnswer {
  static func red(_ request: UUID, tap: UUID = UUID()) -> ClaudeRequestAnswer {
    ClaudeRequestAnswer(request: request, tap: tap, choices: [ClaudeChoice(labels: ["Red"])])
  }
}

@MainActor
final class ClaudeHookBench {
  nonisolated let folder: KageSocketFolder
  nonisolated let received = LockIsolated<[String]>([])
  nonisolated let queries = LockIsolated<[[String: String]]>([])
  var afterTheOwner: (() -> Void)?
  var afterTheAsk: (() -> Void)?
  nonisolated let now = LockIsolated(ContinuousClock.now)
  let waits: ClaudeWaits
  let requests: ClaudeRequests
  var ownsTheTab = true
  var answersTheOwner = true
  var sample: ClaudeChangeSample?
  /// Stands for what Kage reads of a change, in place of the sample's own files.
  var reads: ClaudeChangeAccess.Read?
  /// Stands for the first look at a plan's file.
  var plans: ClaudePlanApprovalAccess.Read?
  private(set) var askedForProjects = 0
  private var server: AgentHookSocketServer?

  init(
    isOn: Bool = true, allowsCommands: @escaping () -> Bool = { false },
    allowsChanges: @escaping () -> Bool = { false }, sendsPlansBack: @escaping () -> Bool = { false },
    modeAfterApproval: @escaping () -> ClaudeModeAfterPlan? = { nil }, runsKage: Bool = true
  ) throws {
    folder = try KageSocketFolder()
    waits = ClaudeWaits(now: { [now] in now.value })
    requests = ClaudeRequests(
      isOn: { isOn }, allowsCommands: allowsCommands, allowsChanges: allowsChanges, sendsPlansBack: sendsPlansBack,
      modeAfterApproval: modeAfterApproval)
    if runsKage { try startKage(at: folder.socketOfThisProcess) }
  }

  nonisolated deinit {}

  func startKage(at socket: String) throws {
    let server = AgentHookSocketServer(socketPathOverride: socket)
    try #require(server.socketPath == socket)
    server.onQuery = { [weak self] resource, params, client in
      guard let self else { return AgentHookSocketServer.sendCommandResponse(clientFD: client, ok: false) }
      if resource == TestKageSocket.lastWord {
        return AgentHookSocketServer.sendCommandResponse(clientFD: client, ok: true)
      }
      received.withValue { $0.append(resource) }
      queries.withValue { $0.append(params.merging(["query": resource]) { $1 }) }
      guard answersTheOwner, let query = ClaudeRequestQuery(rawValue: resource) else { return }
      ClaudeRequestRuntime.respond(
        query, params: params, clientFD: client, requests: requests, waits: waits,
        changes: reads ?? sample?.read ?? ClaudeChangeAccess.live, plans: plans ?? ClaudePlanApprovalAccess.live,
        ownsTab: { _ in self.ownsTheTab },
        project: { _ in
          self.askedForProjects += 1
          return self.sample?.made.project
        })
      if query == .owner { afterTheOwner?() }
      if query == .ask { afterTheAsk?() }
    }
    self.server = server
  }

  func quitKage() {
    server?.shutdown()
    server = nil
    requests.closeAll()
  }

  func remove() {
    quitKage()
    folder.remove()
  }

  nonisolated var state: URL { URL(filePath: folder.home).appending(path: ".claude/sessions/\(getpid()).json") }

  nonisolated func claude(
    is status: String, for waitingFor: String? = nil, since: Any? = nil, version: Any? = nil
  ) throws {
    try FileManager.default.createDirectory(at: state.deletingLastPathComponent(), withIntermediateDirectories: true)
    var json: [String: Any] = ["pid": Int(getpid()), "sessionId": "made-up", "status": status]
    json["waitingFor"] = waitingFor
    json["version"] = version
    json["statusUpdatedAt"] = (since as? Date).map { Int64($0.timeIntervalSince1970 * 1000) } ?? since
    try JSONSerialization.data(withJSONObject: json).write(to: state, options: .atomic)
  }

  /// What Claude Code reports of its prompt to its terminal, which hands it to Kage.
  func reports(_ words: String) {
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: words),
      tab: ClaudeQuestionSamples.tab)
  }

  func claudeAsksToWrite(_ words: String, since: Any? = Date.now) throws {
    try claude(is: "waiting", for: "permission prompt", since: since)
    reports(words)
  }

  nonisolated func claudeAsks() throws { try claude(is: "waiting", for: "input needed") }

  nonisolated static func hookInput(
    _ input: Data = ClaudeQuestionSamples.input(ClaudeQuestionSamples.colour), changing changes: [String: Any?] = [:]
  ) throws -> Data {
    var json: [String: Any] = [
      "hook_event_name": "PermissionRequest", "tool_name": "AskUserQuestion", "session_id": "made-up",
      "tool_input": try JSONSerialization.jsonObject(with: input),
    ]
    for (name, value) in changes { json[name] = value }
    return try JSONSerialization.data(withJSONObject: json)
  }

  nonisolated func environment(_ changes: [String: String] = [:]) -> [String: String] {
    KageCLI.environment(
      socketDirectory: folder.sockets, home: folder.home,
      [
        "SUPACODE_SOCKET_PATH": folder.socketOfThisProcess,
        "SUPACODE_SURFACE_ID": ClaudeQuestionSamples.tab.uuidString,
        "CLAUDE_PID": String(getpid()), "CLAUDE_CODE_SESSION_ATTENDED": "1", "CLAUDE_CODE_ENTRYPOINT": "cli",
      ].merging(changes) { _, new in new }
    ).filter { !$0.value.isEmpty }
  }

  nonisolated func startHook(
    _ input: Data, _ changes: [String: String] = [:], arguments: [String] = [], lifetime: Double = 30
  ) throws -> DeviceGateStream {
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let hook = try DeviceGateStream(
      cli, ["host", "claude-request"] + arguments, environment: environment(changes), lifetime: lifetime)
    do {
      try hook.send(input)
    } catch let error as NSError where (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == Int(EPIPE) {
      return hook
    }
    try hook.closeInput()
    return hook
  }

  nonisolated static let shortestPatienceOfAHook: Duration = .seconds(1)

  func request(
    alsoAsking others: [ClaudeHookBench] = [], askedBy start: () async throws -> DeviceGateStream
  ) async throws -> (hook: DeviceGateStream, request: ClaudeRequest) {
    while true {
      let began = ContinuousClock.now
      let hook = try await start()
      if let request = try await request(of: hook) { return (hook, request) }
      let exit = try #require(await hook.exit())
      try #require(exit.status == 0 && exit.instant - began >= Self.shortestPatienceOfAHook, "it left at once")
      for bench in [self] + others { try await bench.forgetTheHookKageWasTooSlowFor() }
    }
  }

  private func request(of hook: DeviceGateStream) async throws -> ClaudeRequest? {
    while hook.isRunning {
      let open = requests.list(
        tab: ClaudeQuestionSamples.tab, withCommands: true, withChanges: true, withPlans: true)
      if let request = open.last { return request }
      try await pause(0.05)
    }
    return nil
  }

  private func forgetTheHookKageWasTooSlowFor() async throws {
    try await pause(0.5)
    received.setValue([])
    queries.setValue([])
  }

  func pause(_ seconds: Double) async throws { try await Self.pause(seconds) }

  static func pause(_ seconds: Double) async throws {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sleep")
    process.arguments = [String(seconds)]
    process.standardInput = FileHandle.nullDevice
    try await process.runToExit()
  }

  nonisolated var kageWasStarted: Bool {
    FileManager.default.fileExists(atPath: KageCLI.launchMarker(home: folder.home))
  }

  nonisolated var wasTold: Bool { received.value.contains(ClaudeRequestQuery.ask.rawValue) }
}
