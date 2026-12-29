import ConcurrencyExtras
import Dispatch
import Foundation
import Testing

@testable import KageMobileKit

private enum Time {
  case card
  case button
  case both

  func isEnd(_ action: AppFeature.Action) -> Bool {
    switch action {
    case .projects(.chatAnswer(.cardSettled)): self != .button
    case .projects(.chatAnswer(.buttonSettled)): self != .card
    default: false
    }
  }

  func isLook(_ action: AppFeature.Action) -> Bool {
    switch action {
    case .projects(.chatAnswer(.cardShown)): self != .button
    case .projects(.chatAnswer(.buttonShown)): self != .card
    default: false
    }
  }
}

/// How the card before went.
private enum Goes: CaseIterable {
  case putAway
  case withItsChat
}

extension TimedButton {
  /// It needs its own time too, not only the card's.
  fileprivate static let belowTheLastLine: [TimedButton] = [.allowOnce, .sendAgain, .approve, .sendApprovalAgain]
}

/// A card with all it needs for a tap on one button but the time it has to be in sight.
@MainActor
private struct LateCard {
  let phone: ChatAnswerPhone
  let ends: LateEnds
  let button: TimedButton
  let time: Time

  init(_ button: TimedButton, waitingFor time: Time, then next: [ClaudeRequest] = []) async throws {
    (self.button, self.time, ends) = (button, time, LateEnds(time.isEnd))
    phone = try await ChatAnswerPhone.arrivedWithApprovals(ends: ends)
    await phone.list([button.request] + next)
    switch button {
    case .allowOnce, .dontAllow, .approve: break
    case .sendToClaude: await phone.pick("Red")
    case .sendBack: await phone.write("Leave the second step out.")
    case .sendAgain, .sendApprovalAgain:
      await phone.settleWhole()
      if button == .sendAgain { await phone.tapDeny() } else { await phone.tapApprove(TimedButton.mode) }
      await phone.answer(.failure(KageSSHError.closed))
      try #require(phone.says == .unknown)
    }
  }

  var isOver: Bool? {
    phone.card.map { card in
      switch time {
      case .card: card.isSettled
      case .button: card.isButtonSettled
      case .both: card.isSettled && card.isButtonSettled
      }
    }
  }

  func wait(_ duration: Duration) async { await phone.phone.waitForConnections(duration) }

  func comesIntoSight(by view: UUID = ChatAnswerPhone.view) async {
    await phone.show(by: view)
    if TimedButton.belowTheLastLine.contains(button) { await phone.showButton(by: view) }
  }

  func looksAgain() async {
    if time != .button { await phone.show(by: ChatAnswerPhone.laterView) }
    if time != .card { await phone.showButton(by: ChatAnswerPhone.laterView) }
  }

  /// The time runs out, and its end is on its way.
  func runsOut() async throws {
    ends.keep()
    await wait(ChatAnswerPresenter.settling)
    try #require(!ends.kept.isEmpty, "no end is on its way")
  }

  func takesATap() async -> Bool {
    let before = phone.sent.count
    switch button {
    case .allowOnce: await phone.tapAllow()
    case .dontAllow, .sendBack: await phone.tapDeny()
    case .sendToClaude: await phone.tapSend()
    case .approve: await phone.tapApprove(TimedButton.mode)
    case .sendAgain, .sendApprovalAgain:
      guard let tap = phone.answers.taps.first?.id else { return false }
      await phone.send(.sendAgainTapped(tap))
      await phone.chat.acceptTyping()
    }
    return phone.sent.count > before
  }

  func isOff(_ moment: Comment) async {
    #expect(isOver == false, moment)
    #expect(await !takesATap(), moment)
  }

  func takesATapOnlyAfterItsWholeTime() async throws {
    try #require(ends.heard > 0 && ends.kept.isEmpty, "the end of the time before didn't arrive")
    await takesATapAfter700Milliseconds()
  }

  /// Counted from the last thing that started the time.
  func takesATapAfter700Milliseconds() async {
    await isOff("right after it")
    await wait(ChatAnswerPresenter.settling - .milliseconds(1))
    await isOff("after 699 ms")
    await wait(.milliseconds(1))
    #expect(isOver == true, "after 700 ms")
    #expect(await takesATap(), "after 700 ms")
  }
}

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatLateSettleTests {
  private static let tries = 20

  @Test(arguments: TimedButton.allCases)
  func anotherLookAtTheCardStartsItsWholeTime(_ button: TimedButton) async throws {
    let late = try await LateCard(button, waitingFor: .card)
    await late.comesIntoSight()
    try await late.runsOut()
    late.ends.comeBehind(Time.card.isLook)
    await late.looksAgain()
    try await late.takesATapOnlyAfterItsWholeTime()
  }

  @Test(arguments: TimedButton.belowTheLastLine)
  func anotherLookAtTheButtonStartsItsWholeTime(_ button: TimedButton) async throws {
    let late = try await LateCard(button, waitingFor: .button)
    await late.comesIntoSight()
    try await late.runsOut()
    late.ends.comeBehind(Time.button.isLook)
    await late.looksAgain()
    try await late.takesATapOnlyAfterItsWholeTime()
  }

  @Test
  func clearingTheWordsForARefusalStartsTheButtonsWholeTime() async throws {
    let late = try await LateCard(.allowOnce, waitingFor: .button)
    await late.comesIntoSight()
    await late.phone.write("Use make instead.")
    try await late.runsOut()
    late.ends.comeBehind { if case .projects(.chatAnswer(.refusalWordsChanged)) = $0 { true } else { false } }
    await late.phone.write(" ")
    try await late.takesATapOnlyAfterItsWholeTime()
  }

  /// The button's late end alone shows only in the card's state: the card's own time keeps the button off as long.
  @Test(arguments: [(TimedButton.dontAllow, Time.card), (.allowOnce, .button), (.allowOnce, .both)])
  fileprivate func aReplyThatPutsTheButtonsBackStartsTheWholeTime(_ button: TimedButton, _ time: Time) async throws {
    let late = try await LateCard(button, waitingFor: time)
    await late.phone.settleWhole()
    await late.phone.tapDeny()
    await late.looksAgain()
    try await late.runsOut()
    try #require(late.ends.kept.count == (time == .both ? 2 : 1))
    late.ends.comeBehind {
      if case .projects(.typing(.delegate(.actionAnswered))) = $0 { true } else { false }
    }
    await late.phone.reply(.closed)
    #expect(late.phone.says == .notSent(ChatAnswerWords.closed))
    try await late.takesATapOnlyAfterItsWholeTime()
  }

  @Test
  func aCardHiddenStraightAfterItWasShownDoesNotSettle() async throws {
    let late = try await LateCard(.dontAllow, waitingFor: .card)
    let (id, view) = (late.button.request.id, ChatAnswerPhone.view)
    await late.phone.phone.after {
      late.phone.phone.store.send(.projects(.chatAnswer(.cardShown(id, view: view))))
      late.phone.phone.store.send(.projects(.chatAnswer(.cardHidden(id, view: view))))
    }
    await late.wait(ChatAnswerPresenter.settling)
    try #require(late.ends.heard > 0, "the end didn't arrive")
    await late.isOff("it is out of sight")
    await late.phone.show()
    try await late.takesATapOnlyAfterItsWholeTime()
  }

  @Test
  func aButtonHiddenStraightAfterItWasShownDoesNotSettle() async throws {
    let late = try await LateCard(.allowOnce, waitingFor: .button)
    let (id, view) = (late.button.request.id, ChatAnswerPhone.view)
    await late.phone.settle()
    await late.phone.phone.after {
      late.phone.phone.store.send(.projects(.chatAnswer(.buttonShown(id, view: view))))
      late.phone.phone.store.send(.projects(.chatAnswer(.buttonHidden(id, view: view))))
    }
    await late.wait(ChatAnswerPresenter.settling)
    try #require(late.ends.heard > 0, "the end didn't arrive")
    await late.isOff("it is out of sight")
    await late.phone.showButton()
    try await late.takesATapOnlyAfterItsWholeTime()
  }

  @Test(arguments: [(TimedButton.dontAllow, Time.card), (.allowOnce, .button)])
  fileprivate func theNextCardWaitsItsOwnTime(_ button: TimedButton, _ time: Time) async throws {
    let next = AllowSamples.request(2, AllowSamples.whole)
    let late = try await LateCard(button, waitingFor: time, then: [next])
    await late.phone.settle()
    await late.looksAgain()
    try await late.runsOut()
    await late.phone.list([next])
    await late.phone.send(.putAwayTapped)
    #expect(late.phone.card?.request == next)
    late.ends.comeBehind(time.isLook)
    await late.comesIntoSight()
    try await late.takesATapOnlyAfterItsWholeTime()
  }

  @Test(arguments: [(TimedButton.dontAllow, Time.card), (.allowOnce, .button), (.approve, .button)])
  fileprivate func theSameRequestDrawnAgainWaitsItsOwnTime(_ button: TimedButton, _ time: Time) async throws {
    let late = try await LateCard(button, waitingFor: time)
    await late.comesIntoSight()
    try await late.runsOut()
    await late.phone.leaveForTheTerminal()
    #expect(late.phone.answers.card == nil)
    await late.phone.returnToTheChat()
    await late.phone.list([button.request])
    late.ends.comeBehind(time.isLook)
    await late.comesIntoSight(by: ChatAnswerPhone.laterView)
    try await late.takesATapOnlyAfterItsWholeTime()
  }

  /// The end comes when its time is over, while the next card is drawn and nothing of it was in sight.
  @Test(arguments: [(TimedButton.dontAllow, Time.card), (.allowOnce, .button)], Goes.allCases)
  fileprivate func theEndOfACardThatIsGoneDoesNotCountForTheNextOne(
    _ waiting: (TimedButton, Time), _ goes: Goes
  ) async throws {
    let next = AllowSamples.request(2, AllowSamples.whole)
    let late = try await LateCard(waiting.0, waitingFor: waiting.1, then: [next])
    await late.comesIntoSight()
    await late.wait(.milliseconds(300))
    switch goes {
    case .putAway:
      await late.phone.list([next])
      await late.phone.send(.putAwayTapped)
    case .withItsChat:
      await late.phone.leaveForTheTerminal()
      await late.phone.returnToTheChat()
      await late.phone.list([next])
    }
    try #require(late.phone.card?.request == next)
    await late.wait(.milliseconds(400))
    await late.isOff("nothing of it was in sight")
    await late.comesIntoSight()
    await late.takesATapAfter700Milliseconds()
  }

  /// The end counts for the closed card, which takes no tap whatever its time says.
  @Test(arguments: TimedButton.allCases)
  func aCardClosedWhileItsTimeRunsTakesNoTapAndTheNextOneWaitsItsOwnTime(_ button: TimedButton) async throws {
    let next = AllowSamples.request(2, AllowSamples.whole)
    let late = try await LateCard(button, waitingFor: .card)
    await late.comesIntoSight()
    await late.wait(.milliseconds(300))
    await late.phone.list([next])
    try #require(late.phone.card?.request == button.request && late.phone.card?.isLive == false)
    late.ends.countAnew()
    await late.wait(.milliseconds(400))
    try #require(late.ends.heard > 0, "the end didn't arrive")
    #expect(await !late.takesATap(), "the card is closed")
    await late.phone.send(.putAwayTapped)
    try #require(late.phone.card?.request == next)
    let before = late.phone.sent.count
    #expect(late.phone.card?.isSettled == false && late.phone.card?.isButtonSettled == false)
    await late.phone.tapDeny()
    await late.phone.show()
    await late.wait(ChatAnswerPresenter.settling - .milliseconds(1))
    await late.phone.tapDeny()
    #expect(late.phone.sent.count == before, "the next card takes a tap before its 700 ms")
    await late.wait(.milliseconds(1))
    await late.phone.tapDeny()
    #expect(late.phone.sent.count == before + 1, "the next card takes no tap after its 700 ms")
  }

  /// Both ends arrive after the card went with its Mac and another Mac's was drawn.
  @Test
  func theEndsOfAForgottenMacsCardDoNotCountForAnotherMacs() async throws {
    let next = AllowSamples.request(2, AllowSamples.whole)
    let late = try await LateCard(.allowOnce, waitingFor: .both)
    let (phone, mini) = (late.phone.phone, late.phone.phone.view(late.phone.phone.mini))
    await late.phone.chat.passes(5)
    await phone.waitForConnections(ConnectionPulse.interval)
    await late.phone.chat.report()
    try #require(mini.asksInFlight > 0, "mini isn't asked for its snapshot")
    await phone.after { mini.answer(.success(Self.miniWithClaude.answer)) }
    await late.comesIntoSight()
    await late.wait(.milliseconds(300))
    await phone.send(.projects(.forgetFinished(late.phone.tab.mac, .success(()))))
    #expect(late.phone.answers.card == nil)
    await phone.show(.mini, live: false)
    await phone.after { mini.list(ClaudeRequestList(requests: [next], waiting: nil)) }
    try #require(late.phone.answers.card?.request == next && late.phone.answers.card?.tab == phone.tab(.mini))
    await late.wait(.milliseconds(400))
    #expect(late.phone.answers.card?.isSettled == false && late.phone.answers.card?.isButtonSettled == false)
    await late.phone.tapDeny()
    await late.phone.tapAllow()
    #expect(late.phone.sent.isEmpty, "nothing of it was in sight")
    await late.phone.send(.cardShown(next.id, view: ChatAnswerPhone.laterView))
    await late.phone.send(.buttonShown(next.id, view: ChatAnswerPhone.laterView))
    await late.wait(ChatAnswerPresenter.settling - .milliseconds(1))
    await late.phone.tapAllow()
    #expect(late.phone.sent.isEmpty, "after 699 ms")
    await late.wait(.milliseconds(1))
    await late.phone.tapAllow()
    #expect(late.phone.sent.map(\.request) == [next.id], "after 700 ms")
  }

  private static var miniWithClaude: MacSnapshot {
    var snapshot = MacSnapshot.mini()
    snapshot.repositories[0].worktrees[0].tabs[0].agents = [MacSnapshot.Agent(kind: "claude", activity: .idle)]
    snapshot.listsClaudesCommands = true
    return snapshot
  }

  @Test(arguments: [(TimedButton.dontAllow, Time.card), (.allowOnce, .button), (.approve, .button)])
  fileprivate func theNewerTimeCountsAlsoWhenTheOlderBeginsAfterIt(_ button: TimedButton, _ time: Time) async throws {
    let late = try await LateCard(button, waitingFor: time)
    await late.phone.settle()
    let (store, id) = (late.phone.phone.store, button.request.id)
    late.ends.holdBack(time.isLook)
    await late.phone.phone.after {
      for view in [ChatAnswerPhone.view, ChatAnswerPhone.laterView] {
        store.send(.projects(.chatAnswer(time == .card ? .cardShown(id, view: view) : .buttonShown(id, view: view))))
      }
    }
    await late.phone.phone.after { late.ends.letBegin() }
    await late.takesATapAfter700Milliseconds()
  }

  /// Nothing is handed over here: the time runs out while the main thread is busy, as it is while a phone turns.
  /// On a busy Mac the clock alone takes up to 14 seconds a try.
  @Test(.timeLimit(.minutes(5)))
  func anEndThatComesLateByItselfDoesNotCount() async throws {
    let late = try await LateCard(.dontAllow, waitingFor: .card)
    let (phone, id) = (late.phone.phone, late.button.request.id)
    var cameLate = 0
    for number in 1...Self.tries {
      await late.phone.show()
      late.ends.countAnew()
      let clock = phone.clock.connections
      try holdsTheMainThread { await clock.advance(by: ChatAnswerPresenter.settling) }
      phone.store.send(.projects(.chatAnswer(.cardShown(id, view: ChatAnswerPhone.laterView))))
      await phone.settle()
      cameLate += late.ends.heard
      #expect(late.isOver == false, "try \(number)")
      await late.wait(ChatAnswerPresenter.settling - .milliseconds(1))
      #expect(late.isOver == false, "try \(number), after 699 ms")
      await late.wait(.milliseconds(1))
      #expect(late.isOver == true, "try \(number), after 700 ms")
    }
    SupaLogger("ChatLateSettleTests").info("The end came after the new look in \(cameLate) of \(Self.tries) tries.")
  }

  private func holdsTheMainThread(during work: @escaping @Sendable () async -> Void) throws {
    let before = uncheckedUseMainSerialExecutor
    uncheckedUseMainSerialExecutor = false
    defer { uncheckedUseMainSerialExecutor = before }
    let isDone = DispatchSemaphore(value: 0)
    Task.detached(priority: .high) {
      await work()
      isDone.signal()
    }
    try #require(isDone.wait(timeout: .now() + 40) == .success, "the clock never got there")
    Thread.sleep(forTimeInterval: 0.02)
  }
}
