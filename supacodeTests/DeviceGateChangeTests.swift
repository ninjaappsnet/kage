import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// What the published apps were sent and sent themselves, printed by their own code and never made with today's types:
/// Kage 2.6.0 and build 3 of the app, which know questions only, and ios-chat-allow (f0425220), which knows commands.
private nonisolated enum Published {
  static let request = UUID(uuidString: "2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A01")!
  static let empty = #"{"requests":[]}"#
  static let waiting = #"{"requests":[],"waiting":{"kind":"permission","words":"Edit: a.txt"}}"#
  static let question = #"""
    {"requests":[{"id":"2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A01","questions":[{"allowsSeveral":false,"header":"Colour",\#
    "options":[{"description":"Like a post box","label":"Red"},{"description":"Like the sea","label":"Blue"}],\#
    "text":"Which colour?"}]}]}
    """#
  static let command = #"""
    {"requests":[{"command":{"folder":"/Users/someone/project","text":"ls -l"},\#
    "id":"2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A01"}]}
    """#
  static let allow = #"""
    {"decision":"allow","request":"2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A01",\#
    "tap":"2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A02"}
    """#
  static let red = #"""
    {"choices":[{"labels":["Red"]}],"request":"2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A01",\#
    "tap":"2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A02"}
    """#

  /// An encoder's order of names is chance, so it is taken out of both sides.
  static func sorted(_ line: some DataProtocol) throws -> String {
    let json = try JSONSerialization.jsonObject(with: Data(line))
    let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
    return try #require(String(bytes: data, encoding: .utf8))
  }
}

@MainActor
@Suite(.serialized)
struct DeviceGateChangeTests {
  private typealias Samples = ClaudeQuestionSamples

  nonisolated private static let session = DeviceGateHost.session
  nonisolated private static let asksForQuestions = "kage1 requests \(session)"
  nonisolated private static let asksForCommands = "kage1 requests \(session) commands"
  nonisolated private static let asksForChanges = "kage1 requests \(session) commands changes"

  private static func kage() throws -> (host: DeviceGateHost, requests: ClaudeRequests) {
    let host = try DeviceGateHost()
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, allowsChanges: { true })
    host.claudeRequests = requests
    return (host, requests)
  }

  private static func firstLine(_ host: DeviceGateHost, _ command: String, as device: PairedDevice) async throws
    -> Data
  {
    let kageWasTooSlow: Int32 = 69
    var stream = try host.openGate(command, as: device, .view)
    defer { stream.stop() }
    while await !stream.waits(for: "\n"), await stream.exitStatus() == kageWasTooSlow {
      stream = try host.openGate(command, as: device, .view)
    }
    return Data(try #require(stream.bytes.split(separator: UInt8(ascii: "\n")).first))
  }

  @Test func theWordForChangesComesOnlyAfterTheOneForCommands() throws {
    let request = try DeviceGateRequest.parse(Self.asksForChanges).get()
    #expect(request == .requests(session: Self.session, listsCommands: true, listsChanges: true))
    #expect(request.command == Self.asksForChanges)
    #expect(request.target == Self.session)
    #expect(request.action.neededAccess == .view)
    for wrong in [
      Self.asksForQuestions + " changes", Self.asksForQuestions + " changes commands",
      Self.asksForCommands + " Changes", Self.asksForChanges + " changes", Self.asksForChanges + " commands",
      "kage1 requests commands changes", "kage1 answer \(Self.session) changes",
    ] {
      #expect(DeviceGateRequest.parse(wrong) == .failure(.malformed), "\(wrong)")
    }
  }

  @Test(.timeLimit(.minutes(1))) func onlyAnAppThatAsksIsListedAChange() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let (host, requests) = try Self.kage()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let hook = FakeHookConnection()
    let id = try requests.ask(sample, from: hook)
    let asking = try await Self.firstLine(host, Self.asksForChanges, as: device)
    #expect(try DeviceClaudeRequestsWire.list(asking).requests == [ClaudeRequest(id: id, change: sample.change)])
    for command in [Self.asksForQuestions, Self.asksForCommands] {
      #expect(try Published.sorted(try await Self.firstLine(host, command, as: device)) == Published.empty)
    }
    #expect(!hook.wasClosed)
  }

  @Test(.timeLimit(.minutes(2))) func appsFromBeforeGetWhatTheyGotBefore() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let (host, requests) = try Self.kage()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    _ = try requests.ask(sample, from: FakeHookConnection())
    let hook = FakeHookConnection()
    let input = Samples.input(Samples.colour)
    #expect(requests.ask(id: Published.request, tab: Samples.tab, input: input, from: hook.connection))
    for command in [Self.asksForQuestions, Self.asksForCommands] {
      #expect(try Published.sorted(try await Self.firstLine(host, command, as: device)) == Published.question)
    }
    let answer = Data((Published.red + "\n").utf8)
    let sent = try await host.gate("kage1 answer \(Self.session)", as: device, .typing, input: answer)
    #expect(try Published.sorted(Data(sent.output.utf8)) == #"{"reply":"sent"}"#)
    #expect(hook.answers.map(\.choices) == [[ClaudeChoice(labels: ["Red"])]])
  }

  @Test(.timeLimit(.minutes(2))) func anAppThatKnowsCommandsGetsThemAsBefore() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let (host, requests) = try Self.kage()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    _ = try requests.ask(sample, from: FakeHookConnection())
    let hook = FakeHookConnection()
    let command = ClaudeCommandSamples.command
    #expect(requests.ask(id: Published.request, tab: Samples.tab, command: command, from: hook.connection))
    #expect(
      try Published.sorted(try await Self.firstLine(host, Self.asksForCommands, as: device)) == Published.command)
    let answer = Data((Published.allow + "\n").utf8)
    let sent = try await host.gate("kage1 answer \(Self.session)", as: device, .typing, input: answer)
    #expect(try Published.sorted(Data(sent.output.utf8)) == #"{"reply":"sent"}"#)
    #expect(hook.answers.map(\.decision) == [.allow])
  }

  @Test(.timeLimit(.minutes(1)), arguments: [false, true])
  func aPromptWithoutACardIsToldAsBefore(_ asksForCommands: Bool) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    var now = ContinuousClock.now
    let waits = ClaudeWaits(now: { now })
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, allowsChanges: { true })
    _ = try requests.ask(sample, from: FakeHookConnection())
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: "Edit: a.txt"),
      tab: Samples.tab)
    let params = asksForCommands ? ["commands": "1"] : [:]
    let first = try await ClaudeChangeSwitchTests.listJSON(params, requests, waits)
    #expect(try Published.sorted(first) == (asksForCommands ? Published.empty : Published.waiting))
    now += ClaudeWaits.headStartOfTheHook
    let second = try await ClaudeChangeSwitchTests.listJSON(params, requests, waits)
    #expect(try Published.sorted(second) == Published.waiting)
  }

  @Test(.timeLimit(.minutes(1))) func aDroppedAllowanceIsToldAndLoggedByItsNameAlone() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let (host, requests) = try Self.kage()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let hook = FakeHookConnection()
    let id = try requests.ask(sample, from: hook)
    try sample.put("else")
    let line = try DeviceClaudeRequestsWire.line(ClaudeRequestAnswer(request: id, tap: UUID(), decision: .allow))
    for _ in 0..<2 {
      let run = try await host.gate("kage1 answer \(Self.session)", as: device, .typing, input: line)
      #expect(run.status == 0, "\(run)")
      #expect(try Published.sorted(Data(run.output.utf8)) == #"{"reply":"changed"}"#)
    }
    #expect(hook.answers.isEmpty && hook.wasClosed)
    #expect(
      try host.logEntries().last.map { [$0.event.rawValue, $0.action, $0.reason] } == ["refused", "answer", "changed"])
  }

  @Test func theSnapshotSaysThatThisKageKnowsTheWord() throws {
    let inputs = HostSnapshotBuilder.Inputs(
      repositories: [], sidebar: SidebarState(), tabsByWorktree: [:], agents: [], kageVersion: "0", machineName: "m")
    let json = try HostSnapshotBuilder.encodeJSON(HostSnapshotBuilder.build(inputs))
    let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    #expect(snapshot["listsClaudesChanges"] as? Bool == true)
    #expect(snapshot["listsClaudesCommands"] as? Bool == true)
  }

  @Test func aChangeReadsBackAsItWasWritten() throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    var change = sample.change
    change.blankDifferences = [.init(goes: 2, comes: 2)]
    change.hunks.append([.goes(9, "\t\u{202E}x  "), .comes(9, "cafe\u{301}")])
    let list = ClaudeRequestList(requests: [ClaudeRequest(id: UUID(), change: change)])
    #expect(try DeviceClaudeRequestsWire.list(DeviceClaudeRequestsWire.line(list)) == list)
    #expect(list.requests[0].isDecided)
  }

  @Test(arguments: [
    #""change":{}"#, #""change":CHANGE,"questions":[]"#, #""change":CHANGE,"command":{"text":"ls","folder":"/"}"#,
    #""change":ROWLESS"#,
  ])
  func aRequestThatIsNotOneWholeChangeIsUnreadable(_ fields: String) throws {
    func json(_ row: String) -> String {
      #"{"place":"/a","kind":"edited","places":1,"lineCount":{"before":1,"after":1},"#
        + #""lacksLastLineEnd":{"before":false,"after":false},"hunks":[[\#(row)]],"stays":[],"blankDifferences":[]}"#
    }
    let whole = json(#"{"before":1,"text":"x"}"#)
    func request(_ fields: String) -> Data { Data(#"{"id":"\#(UUID().uuidString)",\#(fields)}"#.utf8) }
    #expect(throws: Never.self) {
      try JSONDecoder().decode(ClaudeRequest.self, from: request(#""change":\#(whole)"#))
    }
    let fields = fields.replacing("CHANGE", with: whole).replacing("ROWLESS", with: json(#"{"text":"x"}"#))
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(ClaudeRequest.self, from: request(fields)) }
  }
}
