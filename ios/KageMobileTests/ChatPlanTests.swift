import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatPlanTests {
  private typealias Samples = PlanSamples

  private static let words = "Leave the second step out."

  private static func settled(_ plan: String = Samples.tidy) async throws -> ChatAnswerPhone {
    let phone = try await ChatAnswerPhone.arrivedWithPlans()
    await phone.list([Samples.request(1, plan)])
    await phone.settle()
    return phone
  }

  @Test
  func thePlanGoesBackWithWordsOnceAndNeverWithoutAndIsNeverApproved() async throws {
    let phone = try await Self.settled()
    for words in ["", "  \n\t "] {
      await phone.write(words)
      await phone.tapSendBack()
    }
    #expect(phone.sent.isEmpty, "it went back without a word")
    await phone.showButton()
    await phone.phone.waitForConnections(.seconds(5))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "the app approved a plan")
    await phone.write(Self.words)
    await phone.tapSendBack()
    await phone.tapSendBack()
    #expect(phone.sent.map(\.request) == [Samples.request(1).id] && phone.decisions == [.deny(words: Self.words)])
    await phone.reply(.sent)
    await phone.settle()
    await phone.tapSendBack()
    await phone.tapAllow()
    #expect(phone.says == .sent && phone.sent.count == 1)
    #expect(phone.phone.problems.isEmpty, "\(phone.phone.problems)")
  }

  @Test
  func sendBackNeedsTheCardInSightWithNothingOverItForTheSettlingTimeAndNoScrolling() async throws {
    let phone = try await ChatAnswerPhone.arrivedWithPlans()
    await phone.list([Samples.request(1, Samples.long)])
    await phone.write(Self.words)
    await phone.phone.waitForConnections(.seconds(5))
    await phone.tapSendBack()
    #expect(phone.sent.isEmpty, "a card that was never on the screen took a tap")
    await phone.show()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapSendBack()
    await phone.hide()
    await phone.phone.waitForConnections(.seconds(2))
    await phone.tapSendBack()
    await phone.show()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapSendBack()
    #expect(phone.sent.isEmpty, "it went back before the card had been in sight for 0.7 s")
    await phone.phone.waitForConnections(.milliseconds(1))
    await phone.tapSendBack()
    #expect(phone.decisions == [.deny(words: Self.words)])
  }

  @Test
  func wordsKageRefusesNeverGoOut() async throws {
    let phone = try await Self.settled()
    for words in [String(repeating: "a", count: 4_001), "a\u{1B}[2J", "\u{7}"] {
      await phone.write(words)
      await phone.tapSendBack()
      #expect(phone.card?.refusalWords == words, "the app changed the words")
    }
    #expect(phone.sent.isEmpty)
    let longest = "a\n\t" + String(repeating: "é", count: 3_997)
    await phone.write(longest)
    await phone.tapSendBack()
    #expect(phone.decisions == [.deny(words: longest)])
  }

  @Test
  func theWordsAreThoseOfTheTapAlsoWhenTypingAsksForFaceIDFirst() async throws {
    let phone = try await Self.settled()
    await phone.phone.type(.lockTapped)
    await phone.write(Self.words)
    await phone.send(.denyTapped)
    #expect(phone.sent.isEmpty && phone.phone.biometrics.isAsking)
    await phone.write("Something else")
    await phone.list([Samples.request(2, "Another plan")])
    await phone.phone.after { phone.phone.biometrics.succeed() }
    await phone.chat.acceptTyping()
    #expect(phone.sent.map(\.request) == [Samples.request(1).id] && phone.decisions == [.deny(words: Self.words)])
  }

  @Test
  func whenNobodyKnowsOnlyTheSameWordsGoAgainOnceTheCardSettledAnew() async throws {
    let phone = try await Self.settled()
    await phone.write(Self.words)
    await phone.tapSendBack()
    await phone.answer(.failure(KageSSHError.closed))
    #expect(phone.says == .unknown)
    let tap = try #require(phone.answers.taps.first?.id)
    await phone.send(.sendAgainTapped(tap))
    await phone.write("Something else")
    await phone.tapSendBack()
    #expect(phone.sent.count == 1 && phone.card?.refusalWords == Self.words)
    await phone.settle()
    await phone.tapSendBack()
    #expect(phone.sent.count == 1, "a new tap went out while the first may count")
    await phone.send(.sendAgainTapped(tap))
    await phone.chat.acceptTyping()
    #expect(phone.sent.count == 2 && phone.sent[1] == phone.sent[0])
  }

  @Test
  func afterARefusalByKageTheButtonSettlesAnewAndTheWordsStay() async throws {
    let phone = try await Self.settled()
    await phone.write(Self.words)
    await phone.tapSendBack()
    await phone.reply(.closed)
    #expect(phone.card?.refusalWords == Self.words)
    await phone.tapSendBack()
    #expect(phone.sent.count == 1)
    await phone.settle()
    await phone.tapSendBack()
    #expect(phone.sent.count == 2 && phone.sent[0].tap != phone.sent[1].tap)
  }

  @Test
  func theWordsComeBackWithTheSamePlanAndItsTimeStartsAnew() async throws {
    let phone = try await Self.settled()
    await phone.write(Self.words)
    await phone.leaveForTheTerminal()
    #expect(phone.card == nil && phone.answers.card == nil)
    await phone.tapSendBack()
    await phone.returnToTheChat()
    await phone.list([Samples.request(1)])
    #expect(phone.card?.refusalWords == Self.words && phone.card?.isLive == true)
    await phone.tapSendBack()
    await phone.show()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapSendBack()
    #expect(phone.sent.isEmpty, "the time before the person left still counts")
    await phone.phone.waitForConnections(.milliseconds(1))
    await phone.tapSendBack()
    #expect(phone.decisions == [.deny(words: Self.words)])
  }

  @Test
  func aPlanThatClosedMeanwhileStandsClosedWithTheWordsUntilDone() async throws {
    let phone = try await Self.settled()
    await phone.write(Self.words)
    await phone.leaveForTheTerminal()
    for _ in 0..<2 {
      await phone.returnToTheChat()
      await phone.list([Samples.request(2, "The next plan")])
      #expect(phone.card?.request == Samples.request(1) && phone.card?.isLive == false)
      #expect(phone.card?.refusalWords == Self.words)
      await phone.settle()
      await phone.tapSendBack()
      #expect(phone.sent.isEmpty, "a closed card sent something")
      await phone.leaveForTheTerminal()
    }
    await phone.returnToTheChat()
    await phone.list([Samples.request(2, "The next plan")])
    await phone.send(.putAwayTapped)
    #expect(phone.card?.request.id == Samples.request(2).id && phone.card?.refusalWords == "")
    await phone.leaveForTheTerminal()
    await phone.returnToTheChat()
    await phone.list([])
    #expect(phone.card == nil, "words that were put away came back")
  }

  @Test
  func theWordsStayWithTheirPlanAndTheirTab() async throws {
    let phone = try await Self.settled()
    await phone.write(Self.words)
    let other = ProjectsFeature.OpenTab(mac: phone.tab.mac, tab: MacSnapshot.secondTab)
    await phone.chat.open(other, showing: ChatPages.talk(1, conversation: "second").page(1...1))
    await phone.list([Samples.request(3, "The plan of another tab")])
    #expect(phone.answers.card(in: other)?.refusalWords == "")
    #expect(phone.answers.card(in: other)?.request.id == Samples.request(3).id)
    await phone.chat.open(phone.tab, showing: ChatPages.talk(2).page(1...2))
    await phone.list([Samples.request(1)])
    #expect(phone.card?.refusalWords == Self.words)
  }

  @Test
  func wordsThatWereSentAreNotKept() async throws {
    let phone = try await Self.settled()
    await phone.write(Self.words)
    await phone.tapSendBack()
    await phone.leaveForTheTerminal()
    await phone.reply(.sent)
    await phone.returnToTheChat()
    await phone.list([])
    #expect(phone.card == nil, "\(String(describing: phone.card))")
  }

  @Test
  func wordsKageDidNotTakeAreKeptAlsoWhenItSaysSoMeanwhile() async throws {
    let phone = try await Self.settled()
    await phone.write(Self.words)
    await phone.tapSendBack()
    await phone.leaveForTheTerminal()
    await phone.reply(.closed)
    await phone.returnToTheChat()
    await phone.list([])
    #expect(phone.card?.refusalWords == Self.words && phone.card?.isLive == false)
  }

  @Test
  func forgettingTheMacForgetsTheWords() async throws {
    for isAway in [true, false] {
      let phone = try await Self.settled()
      await phone.write(Self.words)
      if isAway { await phone.leaveForTheTerminal() }
      await phone.phone.send(.projects(.forgetFinished(phone.tab.mac, .success(()))))
      #expect(!"\(phone.answers)".contains(Self.words), "away: \(isAway)")
    }
  }

  @Test
  func onlyAPlansWordsOutliveTheChat() async throws {
    let phone = try await ChatAnswerPhone.arrivedWithPlans()
    for request in [AllowSamples.request(1), ChangeSamples.request(1)] {
      await phone.list([request])
      await phone.write(Self.words)
      await phone.leaveForTheTerminal()
      await phone.returnToTheChat()
      await phone.list([request])
      #expect(phone.card?.refusalWords == "")
      await phone.leaveForTheTerminal()
      await phone.returnToTheChat()
    }
  }
}
