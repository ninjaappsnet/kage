import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// What Kage 2.7.0 wrote for a permission without a card, and what the app of build 4 sends it, printed by the code of
/// tag v2.7.0 (5123eb4c) before a word of this was changed.
private nonisolated enum VersionTwoSeven {
  static let waiting = #"{"requests":[],"waiting":{"words":"approve Write a.txt","kind":"permission"}}"#
  static let empty = #"{"requests":[]}"#
  static let refusal = #"{"ok":false,"error":"Refused."}"#
  static let snapshot = #"""
    {"kageVersion":"0","listsClaudesChanges":true,"listsClaudesCommands":true,"machineName":"m","repositories":[],\#
    "schemaVersion":1,"workspaces":[]}
    """#
  static let asks: [(command: String, params: [String: String])] = [
    ("kage1 requests \(DeviceGateHost.session)", [:]),
    ("kage1 requests \(DeviceGateHost.session) commands", ["commands": "1"]),
    ("kage1 requests \(DeviceGateHost.session) commands changes", ["commands": "1", "changes": "1"]),
  ]

  /// The recording, for the words Claude Code really writes, which have a colon.
  static let waitingForAWrite = waiting.replacing("Write a.txt", with: "Write: a.txt")

  static func sorted(_ json: some DataProtocol) throws -> String {
    let object = try JSONSerialization.jsonObject(with: Data(json))
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    return try #require(String(bytes: data, encoding: .utf8))
  }
}

extension DeviceGateChangeTests {
  private static let tab = ClaudeQuestionSamples.tab
  private static let asksForReasons = "kage1 requests \(DeviceGateHost.session) commands changes reasons"
  private static let words = "approve Write: a.txt"

  /// A Kage whose tab waits for a Write that its hook called too long.
  private static func host() throws -> DeviceGateHost {
    let host = try DeviceGateHost()
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, allowsChanges: { true })
    let now = LockIsolated(ContinuousClock.now)
    let waits = ClaudeWaits(now: { now.value })
    host.claudeRequests = requests
    host.claudeWaits = waits
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: words), tab: tab)
    let headStart = ClaudeWaits.headStartOfTheHook
    now.withValue { $0 += headStart }
    if let wait = waits.openWait(tab: tab) { waits.note(.changeTooLong, tab: tab, wait: wait, tool: "Write") }
    return host
  }

  private static func line(_ host: DeviceGateHost, _ command: String, as device: PairedDevice) async throws -> String {
    let kageWasTooSlow: Int32 = 69
    var stream = try host.openGate(command, as: device, .view)
    defer { stream.stop() }
    while await !stream.waits(for: "\n"), await stream.exitStatus() == kageWasTooSlow {
      stream = try host.openGate(command, as: device, .view)
    }
    return try VersionTwoSeven.sorted(try #require(stream.bytes.split(separator: UInt8(ascii: "\n")).first))
  }

  @Test func theWordForReasonsComesOnlyAfterTheTwoOthers() throws {
    let request = try DeviceGateRequest.parse(Self.asksForReasons).get()
    let session = DeviceGateHost.session
    #expect(request == .requests(session: session, listsCommands: true, listsChanges: true, tellsReasons: true))
    #expect(request.command == Self.asksForReasons)
    #expect(request.action.neededAccess == .view)
    for wrong in [
      "reasons", "commands reasons", "changes reasons", "commands changes reasons reasons",
      "commands changes Reasons", "reasons commands changes",
    ] {
      #expect(DeviceGateRequest.parse("kage1 requests \(session) \(wrong)") == .failure(.malformed), "\(wrong)")
    }
  }

  @Test(.timeLimit(.minutes(2))) func onlyAnAppThatAsksForReasonsIsToldOne() async throws {
    let host = try Self.host()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    #expect(
      try await Self.line(host, Self.asksForReasons, as: device)
        == #"{"requests":[],"waiting":{"kind":"permission","reason":"changeTooLong","words":"approve Write: a.txt"}}"#)
  }

  @Test(.timeLimit(.minutes(2)), arguments: VersionTwoSeven.asks.indices)
  func anAppFromBeforeIsToldWhatItWas(_ index: Int) async throws {
    let host = try Self.host()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let before = try VersionTwoSeven.sorted(Data(VersionTwoSeven.waitingForAWrite.utf8))
    let (command, params) = VersionTwoSeven.asks[index]
    #expect(try await Self.line(host, command, as: device) == before, "\(command)")
    let asked = host.queries.value.filter { $0["resource"] == "claude-requests" }
    #expect(!asked.isEmpty)
    let expected = params.merging(["resource": "claude-requests", "surfaceID": Self.tab.uuidString]) { $1 }
    #expect(asked.allSatisfy { $0 == expected }, "\(asked)")
  }

  @Test func theAppsFromBeforeAskAsTheyDid() throws {
    let session = DeviceGateHost.session
    let requests: [DeviceGateRequest] = [
      .requests(session: session), .requests(session: session, listsCommands: true),
      .requests(session: session, listsCommands: true, listsChanges: true),
    ]
    #expect(requests.map(\.command) == VersionTwoSeven.asks.map(\.command))
    for (request, asks) in zip(requests, VersionTwoSeven.asks) {
      #expect(try DeviceGateRequest.parse(asks.command).get() == request)
    }
  }

  /// Plans came later (`DeviceGatePlanTests`).
  @Test func theSnapshotSaysThatThisKageTellsReasonsAndNothingElseIsNew() throws {
    let inputs = HostSnapshotBuilder.Inputs(
      repositories: [], sidebar: SidebarState(), tabsByWorktree: [:], agents: [], kageVersion: "0", machineName: "m")
    let json = try HostSnapshotBuilder.encodeJSON(HostSnapshotBuilder.build(inputs))
    var snapshot = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    #expect(snapshot.removeValue(forKey: "tellsClaudesReasons") as? Bool == true)
    snapshot["listsClaudesPlans"] = nil
    #expect(
      try VersionTwoSeven.sorted(JSONSerialization.data(withJSONObject: snapshot))
        == VersionTwoSeven.sorted(Data(VersionTwoSeven.snapshot.utf8)))
  }

  @Test func aWordNobodyKnowsYetLeavesTheListReadable() throws {
    let waiting = ClaudeWaiting(kind: .permission, words: Self.words)
    for reason in [#""commandTooLong""#, #""""#, "7", "null", "{}"] {
      let line = #"{"requests":[],"waiting":{"kind":"permission","words":"\#(Self.words)","reason":\#(reason)}}"#
      #expect(try DeviceClaudeRequestsWire.list(Data(line.utf8)).waiting == waiting, "\(reason)")
    }
    let written = String(bytes: try DeviceClaudeRequestsWire.line(ClaudeRequestList(waiting: waiting)), encoding: .utf8)
    #expect(try #require(written).contains("reason") == false)
  }

  /// The reason is one word of a closed list and holds nothing else.
  @Test func theReasonCarriesNothingOfTheChange() {
    #expect(ClaudeWaiting.Reason(rawValue: "changeTooLong") == .changeTooLong)
    #expect(MemoryLayout<ClaudeWaiting.Reason>.size <= 1)
    #expect(Mirror(reflecting: ClaudeWaiting.Reason.changeTooLong).children.isEmpty)
  }

  /// Notifications come from what Claude reports to its terminal. Nothing that sends them knows Kage's list.
  @Test func noNotificationIsMadeFromTheReason() throws {
    let folder = KageSources.root.appending(path: "supacode/Features/DeviceAccess/Push")
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    #expect(files.count >= 10)
    for file in files {
      let text = try String(contentsOf: file, encoding: .utf8)
      for token in ["changeTooLong", "ClaudeWait", "ClaudeRequest", "ClaudeChange"] {
        #expect(!text.contains(token), "\(file.lastPathComponent) names \(token)")
      }
    }
    var judge = PushJudge()
    let report = ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: Self.words)
    #expect(
      judge.judge(report, of: Self.tab, isOnScreen: { false })
        == .changed(PushNews(kind: .permission, text: "Write: a.txt")))
  }
}
