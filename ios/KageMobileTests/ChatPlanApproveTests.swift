import Foundation
import Testing

@testable import KageMobileKit

/// Approving a plan, as the app decides it without its views.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatPlanApproveTests {
  private typealias Samples = PlanSamples

  private static let words = "Leave the second step out."

  @Test(arguments: ClaudeModeAfterPlan.allCases)
  func theTapGoesOutOnceForThisPlanWithTheModeOnTheButton(_ mode: ClaudeModeAfterPlan) async throws {
    let phone = try await ChatAnswerPhone.read(Samples.approvable(mode))
    await phone.tapApprove(mode)
    await phone.tapApprove(mode)
    let tap = try #require(phone.answers.taps.first?.id)
    #expect(phone.sent == [ClaudeRequestAnswer(request: Samples.request(1).id, tap: tap, approvingWith: mode)])
    await phone.reply(.sent)
    await phone.settleWhole()
    await phone.tapApprove(mode)
    #expect(phone.says == .sent && phone.sent.count == 1)
    #expect(phone.phone.problems.isEmpty, "\(phone.phone.problems)")
  }

  @Test
  func theCardAndTheButtonEachNeedTheirTime() async throws {
    let phone = try await ChatAnswerPhone.arrivedWithApprovals()
    await phone.list([Samples.approvable()])
    await phone.show()
    await phone.wait(.seconds(5))
    await phone.tapApprove()
    #expect(phone.sent.isEmpty, "the button was never in sight")
    await phone.showButton()
    await phone.wait(.milliseconds(699))
    await phone.tapApprove()
    await phone.hideButton()
    await phone.wait(.seconds(5))
    await phone.tapApprove()
    await phone.showButton()
    await phone.wait(.seconds(5))
    await phone.hide()
    await phone.tapApprove()
    await phone.show()
    await phone.wait(.milliseconds(699))
    await phone.tapApprove()
    #expect(phone.sent.isEmpty, "a tap before 0.7 s counted")
    await phone.wait(.milliseconds(1))
    await phone.tapApprove()
    #expect(phone.approvals == [.auto])
  }

  @Test(arguments: ClaudeModeAfterPlan.allCases, ClaudeModeAfterPlan.allCases)
  func onlyTheModeOfTheCardGoesOut(_ offered: ClaudeModeAfterPlan, _ tapped: ClaudeModeAfterPlan) async throws {
    let phone = try await ChatAnswerPhone.read(Samples.approvable(offered))
    await phone.tapApprove(tapped)
    #expect(phone.approvals == (offered == tapped ? [tapped] : []))
  }

  @Test(arguments: [
    Samples.request(1), Samples.request(1, approval: .untried(version: "2.1.360")),
    Samples.request(1, approval: .untried(version: nil)),
    Samples.request(1, approval: .onlyOnTheMac), AllowSamples.request(1), ChangeSamples.request(1),
    AnswerSamples.request(1, AnswerSamples.colour),
  ])
  func nothingWithoutAnOfferIsApproved(_ request: ClaudeRequest) async throws {
    let phone = try await ChatAnswerPhone.read(request)
    for mode in ClaudeModeAfterPlan.allCases { await phone.tapApprove(mode) }
    #expect(phone.sent.isEmpty)
  }

  @Test
  func anAllowanceWithoutAModeNeverGoesOut() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.tapAllow()
    #expect(phone.sent.isEmpty)
  }

  @Test
  func wordsInTheFieldTurnItOffAndClearedItsTimeStartsAnew() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.write(Self.words)
    await phone.tapApprove()
    await phone.write("")
    await phone.wait(.milliseconds(699))
    await phone.tapApprove()
    #expect(phone.sent.isEmpty)
    await phone.wait(.milliseconds(1))
    await phone.write("  \n")
    await phone.tapApprove()
    #expect(phone.approvals == [.auto], "spaces are no words")
  }

  @Test
  func theFootDoesNotWaitForTheButton() async throws {
    let phone = try await ChatAnswerPhone.arrivedWithApprovals()
    await phone.list([Samples.approvable()])
    await phone.settle()
    await phone.write(Self.words)
    await phone.tapSendBack()
    #expect(phone.decisions == [.deny(words: Self.words)] && phone.approvals == [nil])
  }

  @Test(
    arguments: [
      (.offered(.auto), .offered(.alwaysAsks)), (.offered(.alwaysAsks), .offered(.changesFiles)),
      (.untried(version: "2.1.360"), .offered(.auto)), (.untried(version: nil), .offered(.auto)),
    ] as [(ClaudePlanApproval, ClaudePlanApproval)])
  func anotherModeIsNamedAndBothTimesStartAnew(_ before: ClaudePlanApproval, _ after: ClaudePlanApproval) async throws {
    guard case .offered(let mode) = after else { return }
    let phone = try await ChatAnswerPhone.read(Samples.request(1, approval: before))
    await phone.list([Samples.request(1, approval: after)])
    #expect(phone.card?.request.plan?.approval == after && phone.card?.modeWasChanged == true)
    #expect(phone.card?.isSettled == false && phone.card?.isButtonSettled == false)
    await phone.wait(.milliseconds(699))
    await phone.tapApprove(mode)
    #expect(phone.sent.isEmpty, "a finger on its way approved another mode")
    await phone.wait(.milliseconds(1))
    await phone.tapApprove(mode)
    #expect(phone.approvals == [mode])
  }

  @Test(arguments: [.untried(version: "2.1.360"), .untried(version: nil), .onlyOnTheMac, nil] as [ClaudePlanApproval?])
  func withoutAnOfferTheButtonIsGoneAndBackItSaysWhetherTheModeChanged(_ gone: ClaudePlanApproval?) async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.list([Samples.request(1, approval: gone)])
    #expect(phone.card?.request.plan?.approval == gone && phone.card?.isLive == true)
    await phone.settleWhole()
    await phone.tapApprove()
    #expect(phone.sent.isEmpty)
    await phone.list([Samples.approvable()])
    let isAnotherChoice = if case .untried = gone { true } else { false }
    #expect(phone.card?.modeWasChanged == isAnotherChoice)
    await phone.tapApprove()
    #expect(phone.sent.isEmpty, "the times didn't start anew")
    await phone.settleWhole()
    await phone.tapApprove()
    #expect(phone.approvals == [.auto])
  }

  @Test
  func changedBackTheCardStillSaysThatItWasChanged() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.list([Samples.approvable(.alwaysAsks)])
    await phone.list([Samples.approvable()])
    #expect(phone.card?.modeWasChanged == true)
    await phone.wait(.milliseconds(700))
    await phone.tapApprove()
    #expect(phone.approvals == [.auto])
  }

  @Test
  func theSameListAgainStartsNothingAnew() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.list([Samples.approvable(), Samples.approvable(.auto, 2)])
    #expect(phone.card?.modeWasChanged == false)
    await phone.tapApprove()
    #expect(phone.approvals == [.auto])
  }

  @Test
  func theTextOfTheCardStaysWhatItWas() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.list([Samples.approvable(.alwaysAsks, 1, "Another plan")])
    #expect(phone.card?.request == Samples.approvable(.alwaysAsks))
  }

  @Test
  func aTapFromBeforeTheChangeKeepsItsModeAndALaterOneWithTheOldModeIsNoTap() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.send(.approveTapped(.init(mode: .auto)))
    await phone.list([Samples.approvable(.alwaysAsks)])
    await phone.chat.acceptTyping()
    #expect(phone.approvals == [.auto])
    await phone.reply(.otherMode)
    await phone.wait(.milliseconds(700))
    await phone.tapApprove(.auto)
    #expect(phone.approvals == [.auto])
    await phone.tapApprove(.alwaysAsks)
    #expect(phone.approvals == [.auto, .alwaysAsks])
  }

  @Test
  func typingsOwnFaceIDIsAskedForOnlyWhileTypingIsLocked() async throws {
    let open = try await ChatAnswerPhone.read()
    let asked = open.phone.biometrics.asked
    await open.tapApprove()
    #expect(open.approvals == [.auto] && open.phone.biometrics.asked == asked)

    let locked = try await ChatAnswerPhone.read()
    await locked.phone.type(.lockTapped)
    await locked.send(.approveTapped(.init(mode: .auto)))
    #expect(locked.sent.isEmpty)
    await locked.phone.after { locked.phone.biometrics.succeed() }
    await locked.chat.acceptTyping()
    #expect(locked.approvals == [.auto])
  }

  @Test
  func whileAnApprovalMayCountNoOtherAnswerGoesOut() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.tapApprove()
    for reply in [nil, KageSSHError.closed] as [KageSSHError?] {
      if let reply { await phone.answer(.failure(reply)) }
      await phone.settleWhole()
      await phone.write(Self.words)
      await phone.tapSendBack()
      await phone.tapApprove()
      #expect(phone.card?.refusalWords == "" && phone.sent.count == 1, "\(String(describing: phone.says))")
    }
    #expect(phone.says == .unknown)
  }

  @Test
  func sendAgainIsTheSameTapWithItsOwnModeAndWaitsLikeTheButton() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.tapApprove()
    await phone.list([Samples.approvable(.alwaysAsks)])
    await phone.answer(.failure(KageSSHError.closed))
    await phone.hideButton()
    await phone.wait(.seconds(5))
    try await phone.tapSendAgain()
    #expect(phone.sent.count == 1, "it went again without its button in sight")
    await phone.showButton()
    await phone.wait(.milliseconds(699))
    try await phone.tapSendAgain()
    #expect(phone.sent.count == 1, "it went again before its time")
    await phone.wait(.milliseconds(1))
    try await phone.tapSendAgain()
    #expect(phone.sent.count == 2 && phone.sent.first == phone.sent.last && phone.approvals.last == .auto)
  }

  @Test
  func sendAgainOfWordsWaitsForNoButton() async throws {
    let phone = try await ChatAnswerPhone.arrivedWithApprovals()
    await phone.list([Samples.approvable()])
    await phone.settle()
    await phone.write(Self.words)
    await phone.tapSendBack()
    await phone.answer(.failure(KageSSHError.closed))
    await phone.wait(.milliseconds(700))
    try await phone.tapSendAgain()
    #expect(phone.decisions == [.deny(words: Self.words), .deny(words: Self.words)])
  }

  @Test(arguments: [ClaudeAnswerReply.refused, .otherMode])
  func afterNothingWasApprovedThePlanCanStillGoBack(_ reply: ClaudeAnswerReply) async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.tapApprove()
    await phone.reply(reply)
    #expect(phone.says == (reply == .otherMode ? .otherMode : .notSent(ChatAnswerWords.refused)))
    await phone.wait(.milliseconds(700))
    await phone.write(Self.words)
    await phone.tapSendBack()
    #expect(phone.decisions == [.allow, .deny(words: Self.words)])
  }

  @Test(arguments: [ClaudeAnswerReply.refused, .otherMode, .changed, .sent, .other])
  func alsoTheSecondTryHearsWhatKageSays(_ reply: ClaudeAnswerReply) async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.tapApprove()
    await phone.answer(.failure(KageSSHError.closed))
    await phone.wait(.milliseconds(700))
    try await phone.tapSendAgain()
    await phone.reply(reply)
    let says: [ClaudeAnswerReply: ChatAnswerState.Says] = [
      .refused: .notSent(ChatAnswerWords.refused), .otherMode: .otherMode, .changed: .changed, .sent: .sent,
      .other: .other,
    ]
    #expect(phone.sent.count == 2 && phone.says == says[reply])
  }

  @Test
  func afterThePlanChangedNothingMoreIsAnsweredHere() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.tapApprove()
    await phone.reply(.changed)
    await phone.settleWhole()
    await phone.tapApprove()
    await phone.write(Self.words)
    await phone.tapSendBack()
    #expect(phone.sent.count == 1 && phone.says == .changed)
  }

  @Test
  func wordsKeptWhileTheChatWasAwayKeepItOffUntilTheyAreCleared() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.write(Self.words)
    await phone.leaveForTheTerminal()
    await phone.returnToTheChat()
    await phone.list([Samples.approvable()])
    await phone.settleWhole()
    await phone.tapApprove()
    #expect(phone.card?.refusalWords == Self.words && phone.sent.isEmpty)
    await phone.write("")
    await phone.tapApprove()
    #expect(phone.sent.isEmpty)
    await phone.wait(.milliseconds(700))
    await phone.tapApprove()
    #expect(phone.approvals == [.auto])
  }

  @Test
  func aPlanThatClosedWhileTheChatWasAwayComesBackWithNothingSettled() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.write(Self.words)
    await phone.leaveForTheTerminal()
    await phone.returnToTheChat()
    await phone.list([])
    let card = try #require(phone.card)
    #expect(!card.isLive && card.refusalWords == Self.words)
    #expect(!card.isSettled && !card.isButtonSettled)
    await phone.write("")
    await phone.settleWhole()
    await phone.tapApprove()
    #expect(phone.sent.isEmpty)
  }

  @Test
  func ofTwoPlansTheSecondIsNeverSaidToBeApproved() async throws {
    let phone = try await ChatAnswerPhone.read()
    await phone.list([Samples.approvable(), Samples.approvable(.auto, 2)])
    await phone.tapApprove()
    await phone.reply(.sent)
    await phone.list([Samples.approvable(.auto, 2)])
    #expect(phone.card?.request.id == Samples.request(1).id && phone.says == .sent)
    await phone.send(.putAwayTapped)
    #expect(phone.card?.request.id == Samples.request(2).id && phone.says == nil)
    await phone.list([])
    let card = try #require(phone.card)
    #expect(!card.isLive && PlanCardWords.ending(after: nil, on: card) == ChatAnswerWords.gone)
    #expect(phone.sent.count == 1)
  }
}
