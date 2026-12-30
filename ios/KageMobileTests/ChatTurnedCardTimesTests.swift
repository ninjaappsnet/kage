import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// A card that is wholly in sight, with one button of it on.
nonisolated enum TimedButton: CaseIterable {
  case allowOnce
  case dontAllow
  case sendToClaude
  case sendAgain
  case sendBack
  case approve
  case sendApprovalAgain

  static let mode = ClaudeModeAfterPlan.alwaysAsks

  var label: String {
    switch self {
    case .allowOnce: "Allow Once"
    case .dontAllow: "Don't Allow"
    case .sendToClaude: "Send to Claude"
    case .sendAgain, .sendApprovalAgain: "Send Again"
    case .sendBack: "Send Back"
    case .approve: Self.mode.button
    }
  }

  @MainActor var request: ClaudeRequest {
    switch self {
    case .allowOnce, .dontAllow, .sendAgain: AllowSamples.request(1, AllowSamples.short)
    case .sendToClaude: AnswerSamples.request(1, AnswerSamples.colour)
    case .sendBack: PlanSamples.request(1, "Read the file, then change it.")
    case .approve, .sendApprovalAgain: PlanSamples.approvable(Self.mode, 1, "Read the file, then change it.")
    }
  }
}

extension ShownCard {
  static func timed(
    _ button: TimedButton, showing page: DeviceChatPage? = ChatPages.talk(2).page(1...2)
  ) async throws -> ShownCard {
    let card = try await ShownCard(showing: page, answering: .withApprovals())
    try card.fillsTheScreen()
    try await card.list([button.request])
    try #require(await card.app.window.becomes { card.allowing?.view != nil })
    switch button {
    case .allowOnce, .dontAllow, .approve: break
    case .sendToClaude: try await card.pick("Red")
    case .sendBack: card.app.send(.projects(.chatAnswer(.refusalWordsChanged("Leave the second step out."))))
    case .sendAgain, .sendApprovalAgain:
      await card.settles()
      try await card.chat.tap(button == .sendAgain ? "Don't Allow" : TimedButton.mode.button)
      try #require(await card.chat.goesOut())
      card.app.typing.answerRun(.failure(KageSSHError.closed))
      try #require(await card.reader.finds("Send Again") != nil, "\(card.reader.labels.suffix(10))")
    }
    try await card.bringsIntoSight(button)
    await card.settles()
    try #require(await card.app.window.becomes { card.isOn(button.label) }, "\(button.label) never comes on")
    return card
  }

  /// The settling time, twice, because one part of the card may be heard after the other.
  func settles() async {
    for _ in 0..<2 {
      await rests()
      await settle()
      await passes()
    }
  }

  fileprivate var tap: ChatAnswerState.Tap? {
    allowing.flatMap { app.state.projects.chatAnswer.tap(on: $0.request.id) }
  }

  /// The rows about the mode make the card of a plan taller than some rooms. What scrolls it starts the button's own
  /// time, so there only the end of the time is seen.
  fileprivate func bringsIntoSight(_ button: TimedButton) async throws {
    await rests()
    guard button == .approve || button == .sendApprovalAgain, try !isWhollyInSight(button.label) else { return }
    try scrollToTheEnd()
    await rests()
  }

  /// Some buttons end just below the card's edge there. Send to Claude has no time of its own that scrolling could
  /// start. Send Again has one, so what the turn alone does to it is seen when the phone is upright again.
  fileprivate func comesIntoSightOnItsSide(_ button: TimedButton) async throws {
    if [.sendAgain, .sendToClaude, .approve, .sendApprovalAgain].contains(button) {
      await rests()
      try scrollToTheEnd()
      await rests()
    }
    if button == .allowOnce, try !isBetweenTheBars(button.label) { try await isOffUntilScrolledIntoSight(button) }
    try #require(try isBetweenTheBars(button.label), "\(button.label) is out of sight: \(places)")
  }

  private func isOffUntilScrolledIntoSight(_ button: TimedButton) async throws {
    await settles()
    #expect(!isOn(button.label), "\(button.label) is on while the card's edge cuts it: \(allowPlaces)")
    try scrollToTheEnd()
    await rests()
  }

  /// No time passes for the app but what the test lets pass, so everything here is counted from the last change.
  func startsItsTimeAnew(
    _ button: TimedButton, _ name: String, _ change: () async throws -> Void
  ) async throws {
    try #require(isOn(button.label), "\(name): \(button.label) is off before")
    try await change()
    try await bringsIntoSight(button)
    #expect(!isOn(button.label), "\(name): \(button.label) stays on")
    await app.clock.advance(by: ChatAnswerPresenter.settling - .milliseconds(1))
    await passes()
    #expect(!isOn(button.label), "\(name): \(button.label) is on after 699 ms")
    await app.clock.advance(by: .milliseconds(1))
    let isOnAgain = await app.window.becomes(within: 3) { isOn(button.label) }
    #expect(isOnAgain, "\(name): \(button.label) is off after 700 ms: \(allowPlaces)")
    if !isOnAgain { await settles() }
  }
}

@MainActor
@Suite(.serialized)
struct ChatTurnedCardTimesTests {
  private nonisolated static func isPhone() async -> Bool { await UIDevice.current.userInterfaceIdiom == .phone }

  private nonisolated static func isPad() async -> Bool { await UIDevice.current.userInterfaceIdiom == .pad }

  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() }, arguments: TimedButton.allCases)
  func turningThePhoneStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    do {
      try await card.startsItsTimeAnew(button, "to its side") {
        try await card.turn(to: .landscapeRight)
        try await card.comesIntoSightOnItsSide(button)
      }
      try await card.startsItsTimeAnew(button, "upright") {
        try await card.turn(to: .portrait)
        try #require(try card.isBetweenTheBars(button.label), "\(button.label) is out of sight: \(card.places)")
      }
    } catch {
      try await card.turn(to: .portrait)
      throw error
    }
  }

  @Test(.timeLimit(.minutes(2)), .enabled("an iPad") { await isPad() }, arguments: TimedButton.allCases)
  func theListOfTabsStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    try await card.startsItsTimeAnew(button, "without the list") { try await card.showsTheListOfTabs(false) }
    try await card.startsItsTimeAnew(button, "with the list") { try await card.showsTheListOfTabs(true) }
  }

  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func anotherWidthStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    let window = card.app.window.window
    let whole = window.frame
    try await card.startsItsTimeAnew(button, "narrower") { window.frame.size.width = whole.width - 60 }
    try await card.startsItsTimeAnew(button, "wider") { window.frame = whole }
  }

  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func anotherTextSizeStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    try await card.startsItsTimeAnew(button, "larger") { card.use(.extraLarge) }
    try await card.startsItsTimeAnew(button, "as before") { card.use(.large) }
  }

  /// Without the message box, which grows with its text, the chat offers the card the same room at every text size.
  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func anotherTextSizeInTheSameRoomStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button, showing: nil)
    try #require(card.app.window.first(ComposeTextView.self) == nil, "the message box is there")
    try await card.startsItsTimeAnew(button, "larger") { card.use(.extraLarge) }
    try await card.startsItsTimeAnew(button, "as before") { card.use(.large) }
  }

  /// The message box has the keyboard, so the card's own words don't change.
  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func aKeyboardThatComesOrGoesStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    let box = try await card.chat.box()
    let keyboard = try ScreenKeyboard()
    try await card.startsItsTimeAnew(button, "the keyboard comes") {
      try #require(box.becomeFirstResponder())
      try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    }
    try await card.startsItsTimeAnew(button, "the keyboard goes") {
      box.resignFirstResponder()
      try #require(await card.app.window.becomes { !keyboard.isUp }, "the keyboard stays")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func aMessageBoxThatGrowsStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    let box = try await card.chat.box()
    let height = box.bounds.height
    try await card.startsItsTimeAnew(button, "the box grows") {
      box.insertText("one\ntwo\nthree")
      try #require(await card.app.window.becomes { box.bounds.height > height + 10 }, "the box stays as it is")
    }
  }

  /// A card may be there before the chat, and the message box comes with the chat.
  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func aMessageBoxThatComesUnderACardStartsTheTimesAnew(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button, showing: nil)
    try #require(card.app.window.first(ComposeTextView.self) == nil, "the message box is there first")
    try await card.startsItsTimeAnew(button, "the box comes") {
      card.app.mac.sendChat(.opened(ChatPages.talk(2).page(1...2)))
      _ = try await card.chat.box()
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aLineMoreInTheCardsFieldLeavesDontAllowOnAsBefore() async throws {
    let card = try await ShownCard.timed(.dontAllow)
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    await card.settles()
    try #require(card.isOn("Don't Allow"))
    let height = field.bounds.height
    let staysOn = await !card.app.window.becomes(within: 4) {
      if field.bounds.height <= height { field.insertText("between green and blue ") }
      return !card.isOn("Don't Allow")
    }
    #expect(field.bounds.height > height, "the field stays one line high")
    #expect(staysOn, "typing turns Don't Allow off")
  }

  @Test(.timeLimit(.minutes(2)))
  func aLineMoreInAPlansFieldLeavesSendBackOnAsBefore() async throws {
    let card = try await ShownCard.timed(.sendBack)
    let field = try await card.ownWords()
    let keyboard = try ScreenKeyboard()
    try #require(field.becomeFirstResponder())
    try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    await card.settles()
    try #require(card.isOn("Send Back"))
    let height = field.bounds.height
    let staysOn = await !card.app.window.becomes(within: 4) {
      if field.bounds.height <= height { field.insertText("between green and blue ") }
      return !card.isOn("Send Back")
    }
    #expect(field.bounds.height > height, "the field stays one line high")
    #expect(staysOn, "typing turns Send Back off")
  }

  @Test(.timeLimit(.minutes(2)))
  func aChoiceAndScrollingLeaveSendToClaudeOnAsBefore() async throws {
    let card = try await ShownCard(answering: .withPlans())
    try card.fillsTheScreen()
    let questions = Array(repeating: AnswerSamples.fruit, count: 6)
    try await card.list([ClaudeRequest(id: AnswerSamples.request(1).id, questions: questions)])
    try #require(await card.app.window.becomes { card.allowing?.view != nil })
    for index in questions.indices {
      card.app.send(.projects(.chatAnswer(.optionTapped(question: index, label: "Apple"))))
    }
    await card.settles()
    try #require(await card.app.window.becomes { card.isOn("Send to Claude") })
    card.app.send(.projects(.chatAnswer(.optionTapped(question: 0, label: "Pear"))))
    let staysOn = await !card.app.window.becomes(within: 1) { !card.isOn("Send to Claude") }
    #expect(staysOn, "a choice turns Send to Claude off")
    try card.scrollToTheEnd()
    let isStillOn = await !card.app.window.becomes(within: 1) { !card.isOn("Send to Claude") }
    #expect(isStillOn, "scrolling turns Send to Claude off")
  }

  /// A finger can come down after the card got another room and before the app looked at it.
  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func aTapInTheSamePassAsATurnDoesNothing(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button)
    let window = card.app.window.window
    let (whole, tries) = (window.frame, card.tap?.tries)
    window.frame = CGRect(x: 0, y: 0, width: whole.width - 60, height: whole.height - 60)
    window.layoutIfNeeded()
    try #require(card.allowing?.isSettled == true, "the app has looked already")
    try #require(card.reader.element(button.label)).accessibilityActivate()
    window.frame = whole
    await card.passes()
    #expect(card.tap?.tries == tries && card.tap?.says != .sending, "the tap counted: \(String(describing: card.tap))")
    #expect(card.app.typing.runsInFlight == 0)
  }

  @Test(.timeLimit(.minutes(2)), arguments: TimedButton.allCases)
  func aTapInTheSamePassAsTheMessageBoxComesDoesNothing(_ button: TimedButton) async throws {
    let card = try await ShownCard.timed(button, showing: nil)
    let (tries, tab) = (card.tap?.tries, try #require(card.app.state.projects.openTab))
    let element = try #require(card.reader.element(button.label))
    card.app.mac.sendChat(.opened(ChatPages.talk(2).page(1...2)))
    for _ in 0..<10_000 where !card.app.state.projects.hasMessageBox(in: tab) { await Task.yield() }
    try #require(card.app.state.projects.hasMessageBox(in: tab))
    card.app.window.window.layoutIfNeeded()
    try #require(card.app.window.first(ComposeTextView.self) != nil, "the message box isn't laid out yet")
    try #require(card.allowing?.isSettled == true, "the app has looked already")
    element.accessibilityActivate()
    await card.passes()
    #expect(card.tap?.tries == tries && card.tap?.says != .sending, "the tap counted: \(String(describing: card.tap))")
    #expect(card.app.typing.runsInFlight == 0)
  }
}
