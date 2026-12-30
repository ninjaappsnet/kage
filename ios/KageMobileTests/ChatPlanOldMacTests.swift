import Foundation
import OSLog
import Testing

@testable import KageMobileKit

/// What each Kage from before plans says in its snapshot, what the app then asks for and what it is told of a plan that
/// waits. The words of 2.7.0 and of the one after it were printed by their own code.
nonisolated enum KageBeforePlans: CaseIterable {
  case twoFive
  case withQuestions
  case withCommands
  case twoSeven
  case withReasons

  /// Tabs aside.
  var snapshot: String {
    switch self {
    case .twoFive, .withQuestions: #"{"kageVersion":"0","machineName":"m","repositories":[],"schemaVersion":1}"#
    case .withCommands:
      #"{"kageVersion":"0","listsClaudesCommands":true,"machineName":"m","repositories":[],"schemaVersion":1}"#
    case .twoSeven:
      #"{"kageVersion":"0","listsClaudesChanges":true,"listsClaudesCommands":true,"machineName":"m","repositories":[],"#
        + #""schemaVersion":1,"workspaces":[]}"#
    case .withReasons:
      #"{"kageVersion":"0","listsClaudesChanges":true,"listsClaudesCommands":true,"machineName":"m","repositories":[],"#
        + #""schemaVersion":1,"tellsClaudesReasons":true,"workspaces":[]}"#
    }
  }

  var asks: String {
    switch self {
    case .twoFive, .withQuestions: "kage1 requests supa-1"
    case .withCommands: "kage1 requests supa-1 commands"
    case .twoSeven: "kage1 requests supa-1 commands changes"
    case .withReasons: "kage1 requests supa-1 commands changes reasons"
    }
  }

  /// Nil for a Kage that doesn't know "kage1 requests".
  var list: String? {
    self == .twoFive ? nil : #"{"requests":[],"waiting":{"kind":"permission","words":"approve plan"}}"#
  }

  static let nothingWaits = #"{"requests":[]}"#
}

extension ScriptedMac.Requests {
  fileprivate var command: String {
    DeviceGateRequest.requests(
      session: "supa-1", listsCommands: listsCommands, listsChanges: listsChanges, tellsReasons: tellsReasons,
      listsPlans: listsPlans
    ).command
  }
}

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatPlanOldMacTests {
  private static let plan = ChatPages(rows: [
    .assistant(text: "I read the files."),
    .step(toolUseID: "p1", name: "ExitPlanMode", summary: "Move the parser"),
  ])

  private static func arrived(_ says: [Bool?]) async throws -> ChatAnswerPhone {
    var chat = try ChatSendPhone()
    (chat.listsCommands, chat.listsChanges, chat.tellsReasons, chat.listsPlans) = (says[0], says[1], says[2], says[3])
    await chat.arrive(showing: plan.page(1...2))
    return ChatAnswerPhone(chat: chat)
  }

  private static func planLine(_ phone: ChatAnswerPhone) throws -> ChatPlanLine? {
    let mac = try #require(phone.chat.state.macs[id: phone.tab.mac])
    return ChatContent(mac, in: phone.chat.state, phone.tab).planLine
  }

  @Test
  func theAppAsksForPlansOnlyWhereTheMacSaysItKnowsAllTheWords() async throws {
    let reasons = "kage1 requests supa-1 commands changes reasons"
    for (says, asks) in [
      ([true, true, true, true], reasons + " plans"), ([true, true, true, nil], reasons),
      ([true, true, true, false], reasons), ([true, true, nil, true], "kage1 requests supa-1 commands changes"),
      ([true, nil, nil, true], "kage1 requests supa-1 commands"), ([nil, nil, nil, true], "kage1 requests supa-1"),
    ] as [([Bool?], String)] {
      let phone = try await Self.arrived(says)
      #expect(phone.studio.requests.map(\.command) == [asks], "\(says)")
    }
  }

  @Test(arguments: KageBeforePlans.allCases)
  func withAKageFromBeforePlansTheAppDoesWhatItDoes(_ kage: KageBeforePlans) async throws {
    let snapshot = try JSONDecoder().decode(MacSnapshot.self, from: Data(kage.snapshot.utf8))
    let phone = try await Self.arrived([
      snapshot.listsClaudesCommands, snapshot.listsClaudesChanges, snapshot.tellsClaudesReasons,
      snapshot.listsClaudesPlans,
    ])
    #expect(phone.studio.requests.map(\.command) == [kage.asks])
    let step = ChatPlanLine.step(ChatPages.id(row: 2))
    #expect(try Self.planLine(phone) == step, "before the Mac said anything")
    guard let line = kage.list else { return }
    let list = try DeviceClaudeRequestsWire.list(Data(line.utf8))
    await phone.list(list.requests, waiting: list.waiting)
    #expect(phone.card == nil)
    #expect(phone.answers.waiting(in: phone.tab) == ClaudeWaiting(kind: .permission, words: "approve plan"))
    #expect(try Self.planLine(phone) == .bar)
    let quiet = try DeviceClaudeRequestsWire.list(Data(KageBeforePlans.nothingWaits.utf8))
    await phone.list(quiet.requests, waiting: quiet.waiting)
    #expect(try Self.planLine(phone) == nil)
  }

  @Test
  func thePlanAndTheWordsAreWrittenAsTheMacWritesAndReadsThem() async throws {
    let phone = try await Self.arrived([true, true, true, true])
    let line = ##"{"requests":[{"id":"AAAAAAAA-0000-4000-8000-000000000001","plan":{"text":"# Tidy up\n\nRead."}}]}"##
    let list = try DeviceClaudeRequestsWire.list(Data(line.utf8))
    await phone.list(list.requests, waiting: list.waiting)
    #expect(phone.card?.request == PlanSamples.request(1, "# Tidy up\n\nRead."))
    await phone.settle()
    await phone.write("Leave it.")
    await phone.tapSendBack()
    let sent = try #require(phone.sent.first)
    let written = try JSONSerialization.jsonObject(with: DeviceClaudeRequestsWire.line(sent)) as? [String: String]
    #expect(
      written == [
        "request": "AAAAAAAA-0000-4000-8000-000000000001", "tap": sent.tap.uuidString, "decision": "deny",
        "words": "Leave it.",
      ])
  }

  @Test(.timeLimit(.minutes(1)))
  func aPlanThatIsTooLongSaysSoWithOneWayToTheTerminal() async throws {
    let sentence = "This plan is too long to show here. Kage's Settings on the Mac name the limits."
    for (reason, says) in [("planTooLong", true), ("planTooWide", false), ("", false)] {
      let card = try await ShownCard(showing: Self.plan.page(1...2), answering: .withPlans(.awaitingInput))
      let line =
        #"{"requests":[],"waiting":{"kind":"permission","words":"approve plan","reason":""# + reason + #""}}"#
      let list = try DeviceClaudeRequestsWire.list(Data(line.utf8))
      try await card.list(list.requests, waiting: list.waiting)
      #expect(await card.shows("Claude asks for permission in the terminal."), "\(card.reader.labels)")
      #expect((card.reader.element(sentence) != nil) == says, "\(card.reader.labels)")
      #expect(card.reader.element(ChatPlanLine.words) != nil, "\(card.reader.labels)")
      #expect(card.reader.all("Open Terminal").count == 1 && card.reader.element("Send Back") == nil)
      #expect(try #require(card.reader.element("Open Terminal")).accessibilityActivate())
      #expect(await card.app.window.becomes { card.app.connection?.face == .terminal })
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [false, true])
  func theLiveConnectionAsksForPlansOnlyWhenItIsTold(_ listsPlans: Bool) async throws {
    let session = try await LiveSession(writing: [])
    defer { session.removeTab() }
    let phone = try await PairedPhone.paired()
    let link = try await MacLink.open(phone.mac.endpoint, key: phone.keys.view.signingKey)
    var lists = link.requests(session.name, true, true, true, listsPlans, false).makeAsyncIterator()
    #expect(try await lists.next() == ClaudeRequestList())
    let asked = try AskedOfKage().requests.filter {
      $0["query"] as? String == "claude-requests"
        && ($0["surfaceID"] as? String)?.uppercased() == session.name.dropFirst("supa-".count).uppercased()
    }
    #expect(!asked.isEmpty)
    #expect(asked.allSatisfy { ($0["plans"] as? String == "1") == listsPlans }, "\(asked)")
    await link.close()
    try await session.end()
  }

  /// The plan is read, approved, in doubt, approved again, and the app is left.
  private static func approvesAPlan(about word: String) async throws {
    let card = try await ShownCard.approvable(.auto, plan: "# \(word)\n\nRead the file.")
    try await card.approves(.auto)
    await card.hears(.failure(KageSSHError.closed))
    try await card.jumpsToTheEnd()
    try await card.chat.tap("Send Again")
    try #require(await card.app.window.becomes { card.app.typing.runsInFlight == 1 })
    await card.hears(.success(AnswerSamples.reply(.sent)))
    #expect(card.app.typing.answered.map(\.answer.mode) == [.auto, .auto])
    card.app.enter(.background)
    await card.passes()
  }

  @Test(.timeLimit(.minutes(2)))
  func aPlanAndTheWordsForItLeaveNoTraceInTheApp() async throws {
    let word = "kageplan\(UUID().uuidString.prefix(8))"
    let words = "kagewords\(UUID().uuidString.prefix(8))"
    let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
    let planted = home.appending(path: "tmp/planted-\(UUID().uuidString)")
    try Data("x \(word)planted y".utf8).write(to: planted)
    defer { try? FileManager.default.removeItem(at: planted) }
    let start = Date()
    Logger(subsystem: "net.ninjaapps.kage.tests", category: "NoTrace").notice("planted-in-the-log")
    let written = try await StandardOutput.written {
      SupaLogger("NoTrace").info("planted-in-the-output")
      let phone = try await Self.arrived([true, true, true, true])
      let request = PlanSamples.request(1, "# \(word)\n\n[\(word)](https://example.com/\(word))")
      await phone.list([request])
      await phone.settle()
      await phone.write(words)
      await phone.leaveForTheTerminal()
      await phone.returnToTheChat()
      await phone.list([request])
      await phone.settle()
      await phone.tapSendBack()
      #expect(phone.decisions == [.deny(words: words)])
      await phone.reply(.sent)
      let card = try await ShownCard(answering: .withPlans())
      try await card.list([request])
      #expect(await card.shows(word))
      card.app.send(.projects(.chatAnswer(.refusalWordsChanged(words))))
      await card.passes()
      card.app.enter(.background)
      await card.passes()
      try await Self.approvesAPlan(about: word)
    }
    #expect(NoTrace.files(below: home, holding: word + "planted") == [planted.lastPathComponent])
    try FileManager.default.removeItem(at: planted)
    let logged = try await OwnLog.messages(since: start)
    #expect(logged.contains { $0.contains("planted-in-the-log") })
    #expect(written.contains("planted-in-the-output"))
    for secret in [word, words] {
      #expect(NoTrace.files(below: home, holding: secret).isEmpty)
      #expect(logged.allSatisfy { !$0.contains(secret) })
      #expect(!written.contains(secret))
    }
  }
}
