import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatAnswerTests {
  private typealias Samples = AnswerSamples

  private static let session = MacSnapshot.session(MacSnapshot.firstTab)

  @Test
  func theCardIsTheRequestKagesHookWasHandedAndComesOnlyFromTheList() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    #expect(phone.studio.requests.map(\.session) == [Self.session])
    #expect(phone.card == nil)
    let request = Samples.request(1, Samples.colour, Samples.fruit)
    await phone.list([request])
    #expect(phone.card?.request == request)
    #expect(phone.card?.session == Self.session)
    #expect(phone.card?.isLive == true && phone.card?.isSettled == false)
    #expect(phone.phone.problems.isEmpty, "\(phone.phone.problems)")
  }

  @Test
  func nothingGoesOutBeforeTheCardHasBeenOnTheScreenFor700Milliseconds() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.pick("Red")
    await phone.phone.waitForConnections(.seconds(2))
    await phone.tapSend()
    #expect(phone.sent.isEmpty, "a card that was never on the screen took a tap")
    await phone.show()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapSend()
    #expect(phone.sent.isEmpty, "the card took a tap before it settled")
    await phone.phone.waitForConnections(.milliseconds(1))
    await phone.tapSend()
    #expect(phone.sent.map(\.choices) == [[ClaudeChoice(labels: ["Red"])]])
    #expect(phone.typing.answered.map(\.session) == [Self.session])
  }

  @Test
  func aCardThatWasCoveredWaitsTheWhole700MillisecondsAgain() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.pick("Red")
    await phone.show()
    await phone.phone.waitForConnections(.milliseconds(600))
    await phone.hide()
    await phone.phone.waitForConnections(.seconds(2))
    #expect(phone.card?.isSettled == false, "it settled while something covered it")
    await phone.show()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapSend()
    #expect(phone.sent.isEmpty, "the time before it was covered still counts")
    await phone.phone.waitForConnections(.milliseconds(1))
    #expect(phone.card?.isSettled == true)
    await phone.hide()
    await phone.tapSend()
    #expect(phone.sent.isEmpty, "a card that settled before it was covered took a tap")
    await phone.settle()
    await phone.tapSend()
    #expect(phone.sent.count == 1)
  }

  @Test
  func aViewThatIsGoneIsNotHeardOnceAnotherOneShowsTheCard() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.pick("Red")
    await phone.settle()
    await phone.show(by: ChatAnswerPhone.laterView)
    #expect(phone.card?.isSettled == false, "a new view of the card took a tap at once")
    await phone.hide()
    await phone.phone.waitForConnections(.milliseconds(700))
    #expect(phone.card?.isSettled == true, "the word of the view that is gone keeps the card from settling")
    await phone.hide(by: ChatAnswerPhone.laterView)
    #expect(phone.card?.isSettled == false)
    await phone.show()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapSend()
    #expect(phone.sent.isEmpty)
    await phone.phone.waitForConnections(.milliseconds(1))
    await phone.tapSend()
    #expect(phone.sent.count == 1)
  }

  @Test
  func coveringTheCardLeavesAnAnswerThatWentOutAsItWas() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    await phone.hide()
    #expect(phone.says == .sending)
    await phone.answer(.failure(KageSSHError.closed))
    #expect(phone.says == .unknown)
    await phone.show()
    await phone.hide()
    #expect(phone.says == .unknown)
    #expect(phone.card?.picks == [ClaudeChoice(labels: ["Red"])], "the choices of the answer changed")
    let tap = try #require(phone.answers.taps.first?.id)
    await phone.settle()
    await phone.send(.sendAgainTapped(tap))
    await phone.chat.acceptTyping()
    await phone.reply(.sent)
    await phone.hide()
    await phone.settle()
    #expect(phone.says == .sent)
    #expect(phone.sent.count == 2 && phone.sent.allSatisfy { $0 == phone.sent[0] })
  }

  @Test
  func itGoesOutOnlyOnceEveryQuestionIsAnsweredAndCarriesExactlyThosePicks() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let request = Samples.request(1, Samples.colour, Samples.fruit)
    await phone.list([request])
    await phone.settle()
    await phone.send(.ownWordsChanged(question: 0, "Teal"))
    await phone.pick("Red")
    #expect(phone.card?.picks.first == ClaudeChoice(labels: ["Red"]), "one choice: a pick takes the place of own words")
    await phone.send(.ownWordsChanged(question: 0, "Teal"))
    #expect(phone.card?.picks.first == ClaudeChoice(own: "Teal"), "one choice: own words take the place of a pick")
    await phone.pick("Red")
    await phone.tapSend()
    #expect(phone.sent.isEmpty, "an answer went out with a question unanswered")
    for label in ["Apple", "Pear", "Plum", "Pear"] { await phone.pick(label, in: 1) }
    await phone.send(.ownWordsChanged(question: 1, "and a lime"))
    await phone.tapSend()
    let tap = try #require(phone.answers.taps.first?.id)
    #expect(
      phone.sent == [
        ClaudeRequestAnswer(
          request: request.id, tap: tap,
          choices: [ClaudeChoice(labels: ["Red"]), ClaudeChoice(labels: ["Apple", "Plum"], own: "and a lime")])
      ])
  }

  @Test
  func theAnswerNamesTheRequestShownAtTheTapAlsoWhenTheListMovedOnBeforeItWentOut() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let (first, second) = (Samples.request(1, Samples.colour), Samples.request(2, Samples.colour))
    await phone.list([first])
    await phone.settle()
    await phone.pick("Red")
    await phone.phone.type(.lockTapped)
    await phone.send(.sendTapped)
    #expect(phone.phone.biometrics.isAsking)
    await phone.list([second])
    #expect(phone.card?.request.id == first.id && phone.card?.isLive == false)
    await phone.phone.after { phone.phone.biometrics.succeed() }
    await phone.chat.acceptTyping()
    #expect(phone.sent.map(\.request) == [first.id])
    #expect(phone.sent.first?.tap == phone.answers.taps.first?.id)
  }

  @Test
  func aNewCardNeverTakesThePlaceOfOneBeingRead() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let (first, second) = (Samples.request(1, Samples.colour), Samples.request(2, Samples.fruit))
    await phone.list([first])
    await phone.settle()
    await phone.list([second, first])
    #expect(phone.card?.request == first && phone.card?.isLive == true && phone.card?.isSettled == true)
    await phone.list([second])
    #expect(phone.card?.request == first && phone.card?.isLive == false, "a closed card left its place")
    await phone.pick("Red")
    await phone.tapSend()
    #expect(phone.sent.isEmpty, "a closed card sent an answer")
    await phone.send(.putAwayTapped)
    #expect(phone.card?.request == second && phone.card?.isSettled == false)
    await phone.pick("Pear")
    await phone.tapSend()
    #expect(phone.sent.isEmpty, "the next card took a tap before it settled")
    await phone.settle()
    await phone.tapSend()
    #expect(phone.sent.map(\.request) == [second.id])
  }

  @Test(
    arguments: [
      (ClaudeAnswerReply.sent, ChatAnswerState.Says.sent), (.other, .other),
      (.closed, .notSent("No longer open. Nothing was sent.")),
      (.refused, .notSent("This answer doesn't fit the question. Nothing was sent.")),
    ])
  func theAppSaysWhatTheMacSaid(_ reply: ClaudeAnswerReply, _ says: ChatAnswerState.Says) async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Blue")
    await phone.tapSend()
    #expect(phone.says == .sending)
    await phone.reply(reply)
    #expect(phone.says == says)
  }

  @Test
  func whenNobodyKnowsTheSameTapGoesAgainAndAClosedAfterThatStaysUnknown() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    await phone.answer(.failure(KageSSHError.closed))
    #expect(phone.says == .unknown)
    await phone.pick("Blue")
    await phone.send(.sendTapped)
    #expect(phone.sent.count == 1, "a new tap went out while the first one may have arrived")
    #expect(phone.card?.picks.first == ClaudeChoice(labels: ["Red"]), "the picks changed while the first may count")
    let tap = try #require(phone.answers.taps.first?.id)
    await phone.send(.sendAgainTapped(tap))
    #expect(phone.sent.count == 2 && phone.sent[1] == phone.sent[0])
    await phone.reply(.closed)
    #expect(phone.says == .unknown, "the first may have been handed over before Kage quit")
    await phone.send(.sendAgainTapped(tap))
    await phone.reply(.sent)
    #expect(phone.says == .sent)
    #expect(phone.sent.allSatisfy { $0 == phone.sent[0] })
  }

  @Test
  func aCardBuiltAgainForAnUnknownAnswerShowsItsChoicesAndSettlesBeforeSendAgain() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let request = Samples.request(1, Samples.colour)
    await phone.list([request])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    await phone.answer(.failure(KageSSHError.closed))
    let tap = try #require(phone.answers.taps.first?.id)
    await phone.phone.send(.projects(.macs(.element(id: phone.tab.mac, action: .faceChosen(.terminal)))))
    await phone.phone.send(.projects(.macs(.element(id: phone.tab.mac, action: .faceChosen(.chat)))))
    await phone.list([request])
    #expect(phone.card?.picks == [ClaudeChoice(labels: ["Red"])], "the card doesn't show what Send Again sends")
    await phone.send(.sendAgainTapped(tap))
    #expect(phone.sent.count == 1, "Send Again went out from a card that hadn't settled")
    await phone.settle()
    await phone.send(.sendAgainTapped(tap))
    await phone.chat.acceptTyping()
    #expect(phone.sent.count == 2 && phone.sent.last == phone.sent.first)
  }

  @Test
  func sendAgainNeedsItsCardLive() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    await phone.answer(.failure(KageSSHError.closed))
    let tap = try #require(phone.answers.taps.first?.id)
    await phone.list([])
    #expect(phone.card?.isLive == false)
    await phone.send(.sendAgainTapped(tap))
    #expect(phone.sent.count == 1, "Send Again went out for a request Kage no longer lists")
    await phone.send(.putAwayTapped)
    await phone.send(.sendAgainTapped(tap))
    #expect(phone.sent.count == 1, "Send Again went out with no card")
  }

  @Test
  func afterAResendNothingButKagesSentOrOtherIsKnown() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    await phone.answer(.failure(KageSSHError.closed))
    let tap = try #require(phone.answers.taps.first?.id)
    for answer: Result<KageSSHOutput, any Error> in [
      .failure(TypingActionProblem.notReached("The Mac closed the typing connection.")),
      .failure(TypingActionProblem.macUnavailable), .success(.refused(.kageNotRunning)),
      .success(.refused(.unknownTarget)),
    ] {
      await phone.send(.sendAgainTapped(tap))
      await phone.chat.acceptTyping()
      await phone.answer(answer)
      #expect(phone.says == .unknown, "the first may have been handed over: \(answer)")
    }
    await phone.send(.sendAgainTapped(tap))
    await phone.reply(.refused)
    #expect(phone.says == .notSent(ChatAnswerWords.refused), "Kage refuses only while the request is open")
  }

  @Test
  func aRefusalBeforeKageWasAskedSaysNothingWasSentAndAFailureAfterItIsUnknown() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    await phone.answer(.success(.refused(.kageNotRunning)))
    #expect(phone.says == .notSent(DeviceGateRefusal.kageNotRunning.message))
    await phone.tapSend()
    #expect(phone.sent.count == 2 && phone.sent[0].tap != phone.sent[1].tap)
    await phone.answer(.success(.refused(.failed)))
    #expect(phone.says == .unknown)
  }

  @Test
  func oneTapCountsAtATime() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    await phone.tapSend()
    #expect(phone.sent.count == 1)
    await phone.reply(.sent)
    await phone.pick("Blue")
    await phone.tapSend()
    #expect(phone.sent.count == 1, "an answered card sent again")
    #expect(phone.card?.picks.first == ClaudeChoice(labels: ["Red"]), "the picks changed after the tap")
  }

  @Test
  func answersGoOnlyOverTheTypingKeyWithTypingUnlocked() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.phone.type(.lockTapped)
    await phone.send(.sendTapped)
    #expect(phone.phone.biometrics.isAsking && phone.sent.isEmpty)
    await phone.phone.after { phone.phone.biometrics.fail(.cancelled) }
    #expect(phone.says == .notSent(TypingActionProblem.notConfirmed.errorDescription ?? ""))
    #expect(phone.sent.isEmpty)
    await phone.send(.sendTapped)
    await phone.phone.after { phone.phone.biometrics.succeed() }
    await phone.chat.acceptTyping()
    #expect(phone.sent.count == 1)
    #expect(phone.typing.connection?.endpoint == phone.phone.studio.endpoint)
    #expect(phone.phone.problems.isEmpty, "\(phone.phone.problems)")
  }

  @Test
  func theListFollowsTheChatOnScreenAndWithoutATapNothingIsAnswered() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    let second = ProjectsFeature.OpenTab(mac: phone.tab.mac, tab: MacSnapshot.secondTab)
    await phone.chat.open(second)
    #expect(phone.studio.requests.map(\.session) == [MacSnapshot.session(MacSnapshot.secondTab)])
    #expect(phone.answers.card == nil)
    await phone.chat.open(phone.tab)
    #expect(phone.studio.requests.map(\.session) == [Self.session])
    await phone.phone.send(.projects(.macs(.element(id: phone.tab.mac, action: .faceChosen(.terminal)))))
    #expect(phone.studio.requests.isEmpty && phone.answers.card == nil)
    await phone.phone.send(.projects(.macs(.element(id: phone.tab.mac, action: .faceChosen(.chat)))))
    await phone.list([Samples.request(2, Samples.colour)])
    await phone.settle()
    await phone.chat.passes(60)
    #expect(phone.sent.isEmpty && phone.typing.answered.isEmpty)
    #expect(phone.phone.problems.isEmpty, "\(phone.phone.problems)")
  }
}
