import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// What the gate sent an app before plans: lines printed by the code of commit 315f696d (ios-change-too-large, merged),
/// before a word of this was changed. For the asks of builds 3 and 4 they are those the code of tag v2.7.0 printed.
private nonisolated enum Today {
  static let empty = #"{"requests":[]}"#
  static let waiting = #"{"requests":[],"waiting":{"kind":"permission","words":"approve plan"}}"#
  static let snapshot = #"""
    {"kageVersion":"0","listsClaudesChanges":true,"listsClaudesCommands":true,"machineName":"m","repositories":[],\#
    "schemaVersion":1,"tellsClaudesReasons":true,"workspaces":[]}
    """#
  /// Build 3 sends the first, build 4 the first three, the app of ios-change-too-large the last.
  static let asks: [(command: String, params: [String: String])] = [
    ("kage1 requests \(DeviceGateHost.session)", [:]),
    ("kage1 requests \(DeviceGateHost.session) commands", ["commands": "1"]),
    ("kage1 requests \(DeviceGateHost.session) commands changes", ["commands": "1", "changes": "1"]),
    (
      "kage1 requests \(DeviceGateHost.session) commands changes reasons",
      ["commands": "1", "changes": "1", "reasons": "1"]
    ),
  ]

  /// The snapshot as the app of build 4 reads it, copied from tag v2.7.0.
  struct Snapshot: Decodable {
    struct Project: Decodable {
      var id: String
      var name: String
    }
    var machineName: String
    var repositories: [Project]
    var listsClaudesCommands: Bool?
    var listsClaudesChanges: Bool?
  }

  static func sorted(_ json: some DataProtocol) throws -> String {
    let object = try JSONSerialization.jsonObject(with: Data(json))
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return try #require(String(bytes: data, encoding: .utf8))
  }
}

@MainActor
@Suite(.serialized)
struct DeviceGatePlanTests {
  private typealias Plans = ClaudePlanSamples

  private static let tab = ClaudeQuestionSamples.tab
  private static let asksForPlans = "kage1 requests \(DeviceGateHost.session) commands changes reasons plans"
  private static let answers = "kage1 answer \(DeviceGateHost.session)"

  private struct Bench {
    let host: DeviceGateHost
    let requests: ClaudeRequests
    let waits: ClaudeWaits
    let device: PairedDevice
    let now: LockIsolated<ContinuousClock.Instant>

    func waitsLongEnough() {
      let headStart = ClaudeWaits.headStartOfTheHook
      now.withValue { $0 += headStart }
    }
  }

  /// A Kage with every switch on, whose tab waits with a plan.
  private static func bench() async throws -> Bench {
    let host = try DeviceGateHost()
    let requests = ClaudeRequests(
      isOn: { true }, allowsCommands: { true }, allowsChanges: { true }, sendsPlansBack: { true })
    let now = LockIsolated(ContinuousClock.now)
    let waits = ClaudeWaits(now: { now.value })
    (host.claudeRequests, host.claudeWaits) = (requests, waits)
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: Plans.words), tab: tab)
    let device = try host.addDevice()
    try await host.startSession()
    return Bench(host: host, requests: requests, waits: waits, device: device, now: now)
  }

  private static func line(_ bench: Bench, _ command: String) async throws -> String {
    let kageWasTooSlow: Int32 = 69
    var stream = try bench.host.openGate(command, as: bench.device, .view)
    defer { stream.stop() }
    while await !stream.waits(for: "\n"), await stream.exitStatus() == kageWasTooSlow {
      stream = try bench.host.openGate(command, as: bench.device, .view)
    }
    return try Today.sorted(try #require(stream.bytes.split(separator: UInt8(ascii: "\n")).first))
  }

  @Test func theWordForPlansComesOnlyAfterTheThreeOthers() throws {
    let request = try DeviceGateRequest.parse(Self.asksForPlans).get()
    let session = DeviceGateHost.session
    #expect(
      request
        == .requests(session: session, listsCommands: true, listsChanges: true, tellsReasons: true, listsPlans: true))
    #expect(request.command == Self.asksForPlans)
    #expect(request.target == session)
    #expect(request.action.neededAccess == .view)
    for wrong in [
      "plans", "commands plans", "commands changes plans", "commands changes plans reasons", "reasons plans",
      "commands changes reasons plans plans", "commands changes reasons Plans", "plans commands changes reasons",
    ] {
      #expect(DeviceGateRequest.parse("kage1 requests \(session) \(wrong)") == .failure(.malformed), "\(wrong)")
    }
    #expect(DeviceGateRequest.parse(Self.answers + " plans") == .failure(.malformed))
  }

  @Test func theAppsFromBeforeAskAsTheyDid() throws {
    let session = DeviceGateHost.session
    let requests: [DeviceGateRequest] = [
      .requests(session: session), .requests(session: session, listsCommands: true),
      .requests(session: session, listsCommands: true, listsChanges: true),
      .requests(session: session, listsCommands: true, listsChanges: true, tellsReasons: true),
    ]
    #expect(requests.map(\.command) == Today.asks.map(\.command))
    for (request, asks) in zip(requests, Today.asks) {
      #expect(try DeviceGateRequest.parse(asks.command).get() == request)
    }
  }

  @Test(.timeLimit(.minutes(1))) func anAppThatAsksIsSentTheTextAndNothingElse() async throws {
    let bench = try await Self.bench()
    defer { bench.host.shutdown() }
    let hook = FakeHookConnection()
    let id = try bench.requests.ask(from: hook)
    let plan = try #require(String(bytes: try JSONEncoder().encode(Plans.text), encoding: .utf8))
    #expect(
      try await Self.line(bench, Self.asksForPlans)
        == Today.sorted(Data(#"{"requests":[{"id":"\#(id.uuidString)","plan":{"text":\#(plan)}}]}"#.utf8)))
    let asked = bench.host.queries.value.filter { $0["resource"] == "claude-requests" }
    let expected = [
      "resource": "claude-requests", "surfaceID": Self.tab.uuidString, "commands": "1", "changes": "1", "reasons": "1",
      "plans": "1",
    ]
    #expect(!asked.isEmpty && asked.allSatisfy { $0 == expected }, "\(asked)")
  }

  /// With a plan open and its switch on, and with one that is too long.
  @Test(.timeLimit(.minutes(2)), arguments: Today.asks.indices, [false, true])
  func anAppThatDoesNotAskIsToldWhatItIsToday(_ index: Int, _ isTooLong: Bool) async throws {
    let bench = try await Self.bench()
    defer { bench.host.shutdown() }
    if isTooLong {
      let wait = try #require(bench.waits.openWait(tab: Self.tab))
      bench.waits.note(.planTooLong, tab: Self.tab, wait: wait, tool: "ExitPlanMode")
    } else {
      _ = try bench.requests.ask(from: FakeHookConnection())
    }
    let (command, params) = Today.asks[index]
    #expect(try await Self.line(bench, command) == (params.isEmpty ? Today.waiting : Today.empty), "\(command)")
    bench.waitsLongEnough()
    #expect(try await Self.line(bench, command) == Today.waiting, "\(command)")
    let asked = bench.host.queries.value.filter { $0["resource"] == "claude-requests" }
    let expected = params.merging(["resource": "claude-requests", "surfaceID": Self.tab.uuidString]) { $1 }
    #expect(!asked.isEmpty && asked.allSatisfy { $0 == expected }, "\(asked)")
  }

  /// With only the plans switch on, the others' lists are those of a Kage with every switch off.
  @Test func thePlansSwitchAloneChangesNoOtherAppsList() async throws {
    let waits = ClaudeWaits()
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: Plans.words), tab: Self.tab)
    let requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { true })
    _ = try requests.ask(from: FakeHookConnection())
    for (_, params) in Today.asks {
      let list = try await ClaudeChangeSwitchTests.listJSON(params, requests, waits)
      #expect(try Today.sorted(list) == Today.waiting, "\(params)")
    }
  }

  @Test(.timeLimit(.minutes(1))) func aPlanWithoutACardIsToldAsWaitingOnlyAfterTheHeadStart() async throws {
    let bench = try await Self.bench()
    defer { bench.host.shutdown() }
    #expect(try await Self.line(bench, Self.asksForPlans) == Today.empty)
    bench.waitsLongEnough()
    #expect(try await Self.line(bench, Self.asksForPlans) == Today.waiting)
    let wait = try #require(bench.waits.openWait(tab: Self.tab))
    bench.waits.note(.planTooLong, tab: Self.tab, wait: wait, tool: "ExitPlanMode")
    #expect(
      try await Self.line(bench, Self.asksForPlans)
        == #"{"requests":[],"waiting":{"kind":"permission","reason":"planTooLong","words":"approve plan"}}"#)
  }

  /// With the plans switch alone on, the head start holds for an app that asked for plans.
  @Test func theHeadStartHoldsWithThePlansSwitchAlone() async throws {
    var now = ContinuousClock.now
    let waits = ClaudeWaits(now: { now })
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: Plans.words), tab: Self.tab)
    let requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { true })
    let params = ["commands": "1", "changes": "1", "reasons": "1", "plans": "1"]
    #expect(try Today.sorted(try await ClaudeChangeSwitchTests.listJSON(params, requests, waits)) == Today.empty)
    now += ClaudeWaits.headStartOfTheHook
    #expect(try Today.sorted(try await ClaudeChangeSwitchTests.listJSON(params, requests, waits)) == Today.waiting)
    let off = ClaudeRequests(isOn: { false })
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: Plans.words), tab: Self.tab)
    #expect(try Today.sorted(try await ClaudeChangeSwitchTests.listJSON(params, off, waits)) == Today.waiting)
  }

  @Test(.timeLimit(.minutes(2))) func wordsNeedTheTypingKeyAndAnAllowanceIsRefused() async throws {
    let bench = try await Self.bench()
    defer { bench.host.shutdown() }
    let hook = FakeHookConnection()
    let id = try bench.requests.ask(from: hook)
    func send(_ decision: ClaudeDecision, _ access: DeviceAccess) async throws -> String {
      let line = try DeviceClaudeRequestsWire.line(ClaudeRequestAnswer(request: id, tap: UUID(), decision: decision))
      return try await bench.host.gate(Self.answers, as: bench.device, access, input: line).output
    }
    #expect(try await !send(Plans.sentBack, .view).contains("reply"))
    for decision in [ClaudeDecision.allow, .deny()] {
      #expect(try Today.sorted(Data(try await send(decision, .typing).utf8)) == #"{"reply":"refused"}"#)
    }
    #expect(hook.answers.isEmpty && !hook.wasClosed)
    #expect(try Today.sorted(Data(try await send(Plans.sentBack, .typing).utf8)) == #"{"reply":"sent"}"#)
    #expect(hook.answers.map(\.decision) == [Plans.sentBack])
  }

  @Test func theSnapshotSaysThatThisKageListsPlansAndNothingElseIsNew() throws {
    let inputs = HostSnapshotBuilder.Inputs(
      repositories: [], sidebar: SidebarState(), tabsByWorktree: [:], agents: [], kageVersion: "0", machineName: "m")
    let json = Data(try HostSnapshotBuilder.encodeJSON(HostSnapshotBuilder.build(inputs)).utf8)
    let read = try JSONDecoder().decode(Today.Snapshot.self, from: json)
    #expect(read.machineName == "m" && read.repositories.isEmpty)
    #expect(read.listsClaudesCommands == true && read.listsClaudesChanges == true)
    var snapshot = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
    #expect(snapshot.removeValue(forKey: "listsClaudesPlans") as? Bool == true)
    #expect(
      try Today.sorted(JSONSerialization.data(withJSONObject: snapshot)) == Today.sorted(Data(Today.snapshot.utf8)))
  }

  @Test func theReasonIsOneClosedWord() {
    #expect(ClaudeWaiting.Reason(rawValue: "planTooLong") == .planTooLong)
    #expect(MemoryLayout<ClaudeWaiting.Reason>.size <= 1)
    #expect(Mirror(reflecting: ClaudeWaiting.Reason.planTooLong).children.isEmpty)
  }
}
