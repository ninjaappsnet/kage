import Foundation
import OSLog
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatChangeTests {
  private typealias Samples = ChangeSamples

  private static let dropped = "Allow Once wasn't passed on: the file changed. Answer in the terminal."

  private static func settled(_ change: ClaudeChange = Samples.short) async throws -> ChatAnswerPhone {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, change)])
    await phone.settleWhole()
    return phone
  }

  @Test
  func aChangeIsDecidedAndNeverAnswered() async throws {
    let phone = try await Self.settled()
    #expect(phone.card?.request == Samples.request(1) && phone.phone.problems.isEmpty)
    await phone.tapSend()
    await phone.pick("Red")
    await phone.send(.ownWordsChanged(question: 0, "Teal"))
    await phone.tapSend()
    #expect(phone.sent.isEmpty, "a change was answered like a question")
    await phone.tapAllow()
    #expect(phone.decisions == [.allow])
  }

  @Test
  func theAppAsksForChangesOnlyWhereTheMacSaysItKnowsTheWord() async throws {
    let (none, commands, both) = ("kage1 requests supa-1", " commands", " commands changes")
    let whole = none + both + " reasons"
    for (says, asks) in [
      ([nil, nil, nil], none), ([false, false, false], none), ([true, nil, nil], none + commands),
      ([true, false, nil], none + commands), ([true, true, nil], none + both), ([true, true, false], none + both),
      ([nil, true, nil], none + both), ([true, true, true], whole),
    ] as [([Bool?], String)] {
      let phone = try await ChatAnswerPhone.arrived(
        listsCommands: says[0], listsChanges: says[1], tellsReasons: says[2])
      let said = phone.studio.requests.map {
        DeviceGateRequest.requests(
          session: "supa-1", listsCommands: $0.listsCommands, listsChanges: $0.listsChanges,
          tellsReasons: $0.tellsReasons
        ).command
      }
      #expect(said == [asks], "commands, changes and reasons: \(says)")
    }
  }

  @Test
  func allowOnceNeedsTheCardAndItselfInSightForTheSettlingTime() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.long)])
    await phone.show()
    await phone.phone.waitForConnections(.seconds(5))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "it was allowed before its last line was in sight")
    await phone.showButton()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "a finger on its way allowed it")
    await phone.hide()
    await phone.phone.waitForConnections(.seconds(2))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "it was allowed under something")
    await phone.settleWhole()
    await phone.tapAllow()
    #expect(phone.decisions == [.allow])
  }

  @Test
  func allowOnceGoesOutForExactlyThisRequestOnce() async throws {
    let phone = try await Self.settled()
    await phone.tapAllow()
    await phone.send(.allowTapped)
    await phone.send(.denyTapped)
    #expect(phone.sent.map(\.request) == [Samples.request(1).id] && phone.decisions == [.allow])
    await phone.reply(.sent)
    await phone.settleWhole()
    await phone.send(.allowTapped)
    #expect(phone.says == .sent && phone.sent.count == 1)
  }

  @Test
  func dontAllowNeedsOnlyTheCardAndTheWordsGoOnlyWithIt() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.long)])
    await phone.tapDeny()
    #expect(phone.sent.isEmpty, "the card took a tap before it settled")
    await phone.settleWhole()
    await phone.send(.refusalWordsChanged("Keep the old name."))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "it was allowed while words against it stood in the field")
    await phone.hideButton()
    await phone.tapDeny()
    #expect(phone.decisions == [.deny(words: "Keep the old name.")])
  }

  @Test
  func theTapWaitsForTypingAndStaysWithItsOwnChange() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.phone.type(.lockTapped)
    await phone.list([Samples.request(1)])
    await phone.settleWhole()
    await phone.send(.allowTapped)
    #expect(phone.sent.isEmpty && phone.phone.biometrics.isAsking)
    await phone.list([Samples.request(2, Samples.long)])
    await phone.phone.after { phone.phone.biometrics.succeed() }
    await phone.chat.acceptTyping()
    #expect(phone.sent.map(\.request) == [Samples.request(1).id])
  }

  @Test
  func buttonsThatComeBackAfterAReplySettleAnew() async throws {
    let phone = try await Self.settled()
    await phone.tapDeny()
    await phone.reply(.closed)
    await phone.tapAllow()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapAllow()
    #expect(phone.decisions == [.deny()], "a finger on its way to Don't Allow allowed the change")
    await phone.phone.waitForConnections(.milliseconds(1))
    await phone.tapAllow()
    #expect(phone.decisions == [.deny(), .allow])
  }

  @Test(arguments: [ClaudeDecision.allow, .deny(words: "Keep the old name.")])
  func whenNobodyKnowsOnlyTheSameDecisionGoesAgain(_ decision: ClaudeDecision) async throws {
    let phone = try await Self.settled()
    if case .deny(let words?) = decision { await phone.send(.refusalWordsChanged(words)) }
    await (decision == .allow ? phone.tapAllow() : phone.tapDeny())
    await phone.answer(.failure(KageSSHError.closed))
    #expect(phone.says == .unknown)
    let tap = try #require(phone.answers.taps.first?.id)
    await phone.send(.sendAgainTapped(tap))
    #expect(phone.sent.count == 1, "it went again before the card settled anew")
    await phone.hideButton()
    await phone.phone.waitForConnections(ChatAnswerPresenter.settling)
    await phone.send(.sendAgainTapped(tap))
    #expect(phone.sent.count == 1, "it went again while its button was out of sight")
    await phone.settleWhole()
    await phone.send(.allowTapped)
    await phone.send(.denyTapped)
    #expect(phone.sent.count == 1, "another decision went out while the first may count")
    await phone.send(.sendAgainTapped(tap))
    await phone.chat.acceptTyping()
    #expect(phone.sent.count == 2 && phone.sent[1] == phone.sent[0] && phone.decisions == [decision, decision])
  }

  @Test
  func aChangeThatClosedIsNeverAllowed() async throws {
    let phone = try await Self.settled()
    await phone.list([Samples.request(2, Samples.long)])
    #expect(phone.card?.request == Samples.request(1) && phone.card?.isLive == false)
    await phone.tapAllow()
    await phone.tapDeny()
    #expect(phone.sent.isEmpty, "a closed card decided something")
  }

  @Test(arguments: [1, 2])
  func aDroppedAllowanceIsSaidAsDroppedAndEndsTheCard(_ tries: Int) async throws {
    let phone = try await Self.settled()
    await phone.tapAllow()
    if tries == 2 {
      await phone.answer(.failure(KageSSHError.closed))
      await phone.settleWhole()
      await phone.send(.sendAgainTapped(try #require(phone.answers.taps.first?.id)))
      await phone.chat.acceptTyping()
    }
    await phone.reply(.changed)
    #expect(phone.says?.words == Self.dropped)
    #expect(phone.answers.mayChoose == false)
    await phone.settleWhole()
    await phone.send(.refusalWordsChanged("Keep the old name."))
    await phone.send(.allowTapped)
    await phone.send(.denyTapped)
    await phone.send(.sendAgainTapped(try #require(phone.answers.taps.first?.id)))
    await phone.chat.acceptTyping()
    #expect(phone.sent.count == tries, "another tap went out for a dropped allowance")
    #expect(phone.card?.refusalWords == "")
  }

  @Test
  func theListMayComeBeforeTheReply() async throws {
    let phone = try await Self.settled()
    await phone.tapAllow()
    await phone.list([])
    #expect(phone.card?.isLive == false && phone.says == .sending)
    await phone.reply(.changed)
    #expect(phone.says?.words == Self.dropped)
  }

  @Test
  func aCardOfEachKindComesAfterTheOtherAndSettlesAnew() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let all = [
      AnswerSamples.request(1, AnswerSamples.colour), AllowSamples.request(2), Samples.request(3), Samples.request(4),
    ]
    for (index, request) in all.enumerated() {
      await phone.list(Array(all[index...]))
      if index > 0 { await phone.send(.putAwayTapped) }
      #expect(phone.card?.request == request && phone.card?.isSettled == false && phone.card?.isButtonSettled == false)
      await phone.tapAllow()
      #expect(phone.sent.count == index, "a new card took a tap at once")
      await phone.settleWhole()
      if index == 0 {
        await phone.pick("Red")
        await phone.tapSend()
      } else {
        await phone.tapAllow()
      }
      await phone.reply(.sent)
    }
    #expect(phone.sent.map(\.request) == all.map(\.id) && phone.decisions == [nil, .allow, .allow, .allow])
  }

  @Test(.timeLimit(.minutes(1)))
  func aChangeLeavesNoTraceInTheApp() async throws {
    let secrets = ["kagepath", "kageline", "kagewords"].map { $0 + String(UUID().uuidString.prefix(8)) }
    let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
    let planted = home.appending(path: "tmp/planted-\(UUID().uuidString)")
    try Data("x \(secrets[1])planted y".utf8).write(to: planted)
    defer { try? FileManager.default.removeItem(at: planted) }
    let start = Date()
    Logger(subsystem: "net.ninjaapps.kage.tests", category: "NoTrace").notice("planted-in-the-log")
    let change = Samples.edited(
      [[.goes(1, "old \(secrets[1])"), .comes(1, "new \(secrets[1])")]], (1, 1), at: "/tmp/\(secrets[0]).txt")
    let written = try await StandardOutput.written {
      SupaLogger("NoTrace").info("planted-in-the-output")
      let phone = try await Self.settled(change)
      await phone.send(.refusalWordsChanged(secrets[2]))
      await phone.tapDeny()
      #expect(phone.decisions == [.deny(words: secrets[2])])
      await phone.reply(.sent)
      let walks: [(Bool, ClaudeAnswerReply)] = [(false, .sent), (true, .sent), (false, .changed), (true, .changed)]
      for (isLostFirst, reply) in walks {
        let phone = try await Self.settled(change)
        await phone.tapAllow()
        if isLostFirst {
          await phone.answer(.failure(KageSSHError.closed))
          await phone.settleWhole()
          await phone.send(.sendAgainTapped(try #require(phone.answers.taps.first?.id)))
          await phone.chat.acceptTyping()
        }
        await phone.reply(reply)
        #expect(phone.says == (reply == .sent ? .sent : .changed) && phone.sent.count == (isLostFirst ? 2 : 1))
      }
      let card = try await ShownCard()
      try await card.list([Samples.request(1, change)])
      #expect(await card.shows(secrets[1]))
    }
    #expect(NoTrace.files(below: home, holding: secrets[1] + "planted") == [planted.lastPathComponent])
    try FileManager.default.removeItem(at: planted)
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let logged = try store.getEntries(at: store.position(date: start)).map(\.composedMessage)
    #expect(logged.contains { $0.contains("planted-in-the-log") } && written.contains("planted-in-the-output"))
    for secret in secrets {
      #expect(NoTrace.files(below: home, holding: secret).isEmpty)
      #expect(logged.allSatisfy { !$0.contains(secret) } && !written.contains(secret))
    }
  }
}
