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

/// A connection of a hook that isn't there: it says what Kage wrote into it.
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

/// A home with a Claude that waits, a running Kage and the sockets between them, all in a temporary folder.
@MainActor
final class ClaudeHookBench {
  nonisolated let folder: KageSocketFolder
  nonisolated let received = LockIsolated<[String]>([])
  let requests: ClaudeRequests
  var ownsTheTab = true
  var answersTheOwner = true
  private let asked: AsyncStream<Void>
  private let ask: AsyncStream<Void>.Continuation
  private var server: AgentHookSocketServer?

  init(isOn: Bool = true, runsKage: Bool = true) throws {
    folder = try KageSocketFolder()
    (asked, ask) = AsyncStream<Void>.makeStream()
    requests = ClaudeRequests(isOn: { isOn })
    if runsKage { try startKage(at: folder.socketOfThisProcess) }
  }

  nonisolated deinit {}

  func startKage(at socket: String) throws {
    let server = AgentHookSocketServer(socketPathOverride: socket)
    try #require(server.socketPath == socket)
    server.onQuery = { [weak self] resource, params, client in
      guard let self else { return AgentHookSocketServer.sendCommandResponse(clientFD: client, ok: false) }
      received.withValue { $0.append(resource) }
      guard answersTheOwner, let query = ClaudeRequestQuery(rawValue: resource) else { return }
      ClaudeRequestRuntime.respond(
        query, params: params, clientFD: client, requests: requests, ownsTab: { _ in self.ownsTheTab })
      if query == .ask { ask.yield() }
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

  nonisolated func claude(is status: String, for waitingFor: String? = nil) throws {
    try FileManager.default.createDirectory(at: state.deletingLastPathComponent(), withIntermediateDirectories: true)
    var json: [String: Any] = ["pid": Int(getpid()), "sessionId": "made-up", "status": status]
    json["waitingFor"] = waitingFor
    try JSONSerialization.data(withJSONObject: json).write(to: state, options: .atomic)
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

  /// The newest request of the tab, once the next hook has reached Kage.
  func nextRequest(in tab: UUID = ClaudeQuestionSamples.tab) async -> ClaudeRequest? {
    for await _ in asked { return requests.list(tab: tab).last }
    return nil
  }

  func pause(_ seconds: Double) async throws {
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
