import ComposableArchitecture
import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension ShownChat {
  fileprivate init(app: AppWithMac, reader: AccessibilityClient) {
    self.app = app
    self.reader = reader
  }
}

extension ShownCard {
  fileprivate init(of chat: ShownChat) { self.chat = chat }
}

/// The chat with a plan of Claude's in it, as the device shows it.
@MainActor
private struct ShownPlan {
  static let words =
    "Answer this plan in the terminal. Each choice there also decides what Claude may do without asking."
  static let waiting = ClaudeWaiting(kind: .permission, words: "Claude needs your approval for the plan")
  static let barTitle = "Claude asks for permission in the terminal."

  let app: AppWithMac
  let reader: AccessibilityClient

  static let talk = ChatPages(rows: [
    .assistant(text: "I read the files."),
    .step(toolUseID: "p1", name: "ExitPlanMode", summary: "Move the parser"),
  ])

  init(
    showing page: DeviceChatPage = talk.page(1...2), activity: MacSnapshot.Activity = .idle, listsPlans: Bool = false
  ) async throws {
    app = try AppWithMac()
    reader = AccessibilityClient(app.window)
    app.window.window.makeKeyAndVisible()
    try #require(await app.connects(answering: listsPlans ? .withPlans(activity) : .withClaude(activity)))
    app.open(MacSnapshot.firstTab)
    let hasOpened = await app.window.becomes { [app] in !app.mac.chats.isEmpty }
    try #require(hasOpened, "no chat was opened")
    app.mac.sendChat(.opened(page))
    try #require(await reader.finds { $0.contains("Move the parser") } != nil, "\(reader.labels)")
  }

  var chat: ShownChat { ShownChat(app: app, reader: reader) }

  func list(_ requests: [ClaudeRequest] = [], waiting: ClaudeWaiting? = nil) async throws {
    let wasOpened = await app.window.becomes { !app.mac.requests.isEmpty }
    try #require(wasOpened, "no requests channel was opened")
    app.mac.list(ClaudeRequestList(requests: requests, waiting: waiting))
    try #require(
      await app.window.becomes {
        app.state.projects.chatAnswer.listed?.list == ClaudeRequestList(requests: requests, waiting: waiting)
      })
  }

  var sentences: [NSObject] { found(Self.words) }
  var buttons: [NSObject] { reader.all("Open Terminal") }

  /// The button that follows the sentence, when others stand further down.
  private var planButton: NSObject? {
    guard let sentence = sentences.first?.accessibilityFrame else { return nil }
    return buttons.filter { $0.accessibilityFrame.minY >= sentence.maxY - 0.5 }
      .min { $0.accessibilityFrame.minY < $1.accessibilityFrame.minY }
  }

  private func found(_ part: String) -> [NSObject] {
    Set(reader.labels.filter { $0.contains(part) }).flatMap(reader.all)
  }

  private func frame(_ part: String) -> CGRect? { found(part).first?.accessibilityFrame }

  /// A snapshot asked for from now on.
  func answersALaterSnapshot(_ activity: MacSnapshot.Activity) async throws {
    for _ in 0..<3 where app.mac.asksInFlight == 0 { await app.clock.advance(by: ConnectionPulse.interval) }
    try #require(await app.window.becomes { app.mac.asksInFlight == 1 })
    app.mac.answer(.success(MacSnapshot.withPlans(activity).answer))
  }

  private func settles(_ isThere: () -> Bool) async {
    _ = await app.window.becomes(isThere)
    _ = await app.window.becomes(within: 0.3) { false }
  }

  /// A button that stands out has a fill that isn't the white behind the chat.
  private var buttonIsDrawn: Bool {
    guard let button = planButton?.accessibilityFrame else { return false }
    let fill = app.window.pixel(at: CGPoint(x: button.minX + 6, y: button.midY))
    return fill.prefix(3).contains { $0 < 240 }
  }

  private func saysItOnce(_ count: Int = 1) -> Bool { sentences.count == 1 && buttons.count == count }

  private var sentenceAboveButton: Bool {
    guard let sentence = sentences.first?.accessibilityFrame, let button = planButton?.accessibilityFrame else {
      return false
    }
    return sentence.maxY <= button.minY + 0.5 && button.minY - sentence.maxY < 40
  }

  func saysItUnderTheStep(
    _ lastOfTheStep: String = "Move the parser", buttons count: Int = 1, _ place: SourceLocation = #_sourceLocation
  ) async {
    await settles { saysItOnce(count) && sentenceAboveButton && frame(Self.barTitle) == nil }
    #expect(sentences.count == 1, "\(reader.labels)", sourceLocation: place)
    #expect(buttons.count == count, "\(reader.labels)", sourceLocation: place)
    #expect(sentenceAboveButton, "the button isn't below the sentence", sourceLocation: place)
    await settles { buttonIsDrawn }
    #expect(buttonIsDrawn, "the button isn't drawn", sourceLocation: place)
    #expect(frame(Self.barTitle) == nil, "the bar stands: \(reader.labels)", sourceLocation: place)
    guard let line = frame(lastOfTheStep), let sentence = sentences.first?.accessibilityFrame else { return }
    let gap = sentence.minY - line.maxY
    #expect(gap > -0.5 && gap < 40, "\(gap) below the step: \(reader.labels)", sourceLocation: place)
  }

  func saysItInTheBar(_ place: SourceLocation = #_sourceLocation) async {
    await settles { saysItOnce() && frame(Self.barTitle) != nil }
    #expect(sentences.count == 1, "\(reader.labels)", sourceLocation: place)
    #expect(buttons.count == 1, "\(reader.labels)", sourceLocation: place)
    guard let title = frame(Self.barTitle), let sentence = sentences.first?.accessibilityFrame,
      let step = frame("Move the parser"), let claudes = frame("Claude's words, shortened"),
      let button = buttons.first?.accessibilityFrame
    else {
      Issue.record("no bar: \(reader.labels)", sourceLocation: place)
      return
    }
    #expect(step.maxY <= title.minY && title.maxY <= sentence.minY, "\(reader.labels)", sourceLocation: place)
    #expect(sentence.maxY <= claudes.minY, "Claude's words come before Kage's", sourceLocation: place)
    #expect(claudes.maxY <= button.minY, "the button isn't below the words", sourceLocation: place)
  }

  func saysNothing(buttons left: Int = 0, _ place: SourceLocation = #_sourceLocation) async {
    await settles { sentences.isEmpty && buttons.count == left }
    #expect(sentences.isEmpty, "\(reader.labels)", sourceLocation: place)
    #expect(buttons.count == left, "\(reader.labels)", sourceLocation: place)
  }
}

@MainActor
@Suite(.serialized)
struct ChatPlanLineTests {
  @Test(.timeLimit(.minutes(1)))
  func withTheBarUpTheBarSaysItAboveItsButton() async throws {
    let plan = try await ShownPlan(activity: .awaitingInput)
    try await plan.list(waiting: ShownPlan.waiting)
    await plan.saysItInTheBar()
    #expect(plan.reader.element("Claude is waiting for you.") != nil, "\(plan.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func atTheLargestTextTheBarKeepsItsButtonInSightAndSaysItRightBelowItsFirstWords() async throws {
    let plan = try await ShownPlan(activity: .awaitingInput)
    let shown = ShownCard(of: plan.chat)
    try shown.fillsTheScreen()
    shown.use(.accessibilityExtraExtraExtraLarge)
    try await plan.list(waiting: ShownPlan.waiting)
    try #require(await plan.reader.finds(ShownPlan.words) != nil, "\(plan.reader.labels)")
    let isInSight = await plan.app.window.becomes { (try? shown.isBetweenTheBars("Open Terminal")) == true }
    #expect(isInSight, "\(shown.places)")
    let parts = [ShownPlan.barTitle, ShownPlan.words, "Claude's words, shortened"]
    #expect(shown.order(of: parts) == parts)
    let (seen, title) = try (shown.seen(), #require(shown.frame(ShownPlan.barTitle)))
    let (sentence, button) = try (#require(shown.frame(ShownPlan.words)), #require(shown.frame("Open Terminal")))
    #expect(title.minY >= seen.minY - 1 && title.maxY <= seen.maxY + 1, "the first words aren't in sight: \(title)")
    #expect(sentence.minY < seen.maxY, "the sentence doesn't begin in sight: \(sentence) in \(seen)")
    #expect(button.minY >= seen.maxY - 1, "the button scrolls with the words: \(button) in \(seen)")
    try shown.scrollToTheEnd()
    let scrolls = await plan.app.window.becomes { (shown.frame(ShownPlan.words)?.minY ?? 0) < sentence.minY }
    #expect(scrolls, "the sentence doesn't scroll: \(shown.places)")
    #expect(try #require(shown.frame("Open Terminal")) == button, "the button moved")
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacThatReportsNothingHasItUnderTheStep() async throws {
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
  }

  @Test(.timeLimit(.minutes(1)))
  func withAClosedCardStandingItIsUnderTheStep() async throws {
    let plan = try await ShownPlan()
    try await plan.list([AnswerSamples.request(1, AnswerSamples.colour)])
    await plan.saysNothing()
    try await plan.list(waiting: ShownPlan.waiting)
    try #require(await plan.reader.finds("Done") != nil, "\(plan.reader.labels)")
    await plan.saysItUnderTheStep()
  }

  @Test(.timeLimit(.minutes(1)))
  func besideAStatusBarThatOffersTheTerminalThereIsOneButton() async throws {
    let plan = try await ShownPlan(activity: .awaitingInput)
    try #require(await plan.reader.finds("Claude is waiting for you.") != nil, "\(plan.reader.labels)")
    await plan.saysItUnderTheStep()
  }

  @Test(.timeLimit(.minutes(1)))
  func aNoticeThatOffersTheTerminalKeepsItsButton() async throws {
    let plan = try await ShownPlan()
    try await plan.chat.write("Yes, do it")
    try await plan.chat.tap("Send")
    try #require(await plan.chat.goesOut())
    try plan.chat.answer(.notTyped(.waiting))
    try #require(await plan.reader.finds { $0.hasPrefix("Not sent: Claude is waiting") } != nil)
    await plan.saysItUnderTheStep(buttons: 2)
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageThatMayHaveArrivedKeepsItsButton() async throws {
    let plan = try await ShownPlan()
    try await plan.chat.write("Yes, do it")
    try await plan.chat.tap("Send")
    try #require(await plan.chat.goesOut())
    plan.app.typing.answerRun(.failure(KageSSHError.closed))
    try #require(await plan.reader.finds("Send Again") != nil, "\(plan.reader.labels)")
    await plan.saysItUnderTheStep(buttons: 2)
  }

  @Test(.timeLimit(.minutes(1)))
  func whenTheMacReportsNoWaitingNeitherStands() async throws {
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
    try await plan.list()
    await plan.saysNothing()
  }

  @Test(.timeLimit(.minutes(1)))
  func onceTheResultArrivedNeitherStands() async throws {
    let answered = ChatPages(rows: ShownPlan.talk.rows + [.result(toolUseID: "p1", isError: false, isHidden: false)])
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
    plan.app.mac.sendChat(.added(answered.page(3...3)))
    await plan.saysNothing()
  }

  @Test(.timeLimit(.minutes(1)))
  func onceAnotherRowFollowsNeitherStands() async throws {
    let going = ChatPages(rows: ShownPlan.talk.rows + [.assistant(text: "Going on.")])
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
    plan.app.mac.sendChat(.added(going.page(3...3)))
    try #require(await plan.reader.finds("Going on.") != nil)
    await plan.saysNothing()
  }

  @Test(.timeLimit(.minutes(1)))
  func aPlanFurtherUpHasNeitherAndOnlyTheLastOneHasThem() async throws {
    let twice = ChatPages(
      rows: ShownPlan.talk.rows + [
        .assistant(text: "You said no."), .step(toolUseID: "p2", name: "ExitPlanMode", summary: "Keep the parser"),
      ])
    let plan = try await ShownPlan(showing: twice.page(1...4))
    try #require(await plan.reader.finds { $0.contains("Keep the parser") } != nil)
    await plan.saysItUnderTheStep("Keep the parser")
  }

  @Test(.timeLimit(.minutes(1)))
  func anotherToolThatWaitsHasNeither() async throws {
    let command = ChatPages(rows: [
      .step(toolUseID: "t1", name: "Bash", summary: "Move the parser")
    ])
    let plan = try await ShownPlan(showing: command.page(1...1))
    await plan.saysNothing()
  }

  @Test(.timeLimit(.minutes(1)))
  func onceClaudeHasEndedNeitherStands() async throws {
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
    plan.app.mac.sendChat(.ended)
    try #require(await plan.reader.finds("Claude has ended.") != nil, "\(plan.reader.labels)")
    await plan.saysNothing(buttons: 1)
  }

  @Test(.timeLimit(.minutes(1)))
  func onceKageFindsNoClaudeThereNeitherStands() async throws {
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
    plan.app.mac.endChats(
      throwing: SessionWatchProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.unknownTarget.message))
    try #require(
      await plan.reader.finds("Kage found no running Claude in this tab.") != nil, "\(plan.reader.labels)")
    await plan.saysNothing(buttons: 1)
  }

  @Test(.timeLimit(.minutes(1)))
  func whileTheChatShowsItsStartNoticeNeitherStands() async throws {
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
    plan.app.mac.sendChat(.starting(DeviceClaudeStart()))
    try #require(await plan.reader.finds { $0.contains("Claude is starting") } != nil, "\(plan.reader.labels)")
    await plan.saysNothing(buttons: 1)
  }

  @Test(.timeLimit(.minutes(1)))
  func openedItIsStillUnderTheStepBelowThePlanAndNothingElseIsAsked() async throws {
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
    #expect(plan.app.mac.chats.first?.asks.isEmpty == true, "showing it asked the Mac")
    let channels = plan.app.mac.requests.count
    let step = try #require(await plan.reader.finds { $0.contains("Move the parser") })
    #expect(step.accessibilityActivate())
    try #require(await plan.app.window.becomes { plan.app.mac.chats.first?.asks.count == 1 })
    plan.app.mac.sendChat(
      .details(
        DeviceChatDetails(
          conversation: "first", toolUseID: "p1", path: nil, input: #"{"plan": "Read the files first."}"#, diff: nil,
          output: nil, isCut: false)))
    try #require(await plan.reader.finds("Read the files first.") != nil, "\(plan.reader.labels)")
    await plan.saysItUnderTheStep("Read the files first.")
    #expect(plan.app.mac.requests.count == channels)
  }

  @Test(.timeLimit(.minutes(1)))
  func itsButtonOpensTheTerminal() async throws {
    let plan = try await ShownPlan()
    await plan.saysItUnderTheStep()
    let button = try #require(plan.buttons.first)
    #expect(button.accessibilityActivate())
    #expect(await plan.app.window.becomes { plan.app.mac.chats.isEmpty && plan.app.mac.channels.count == 1 })
  }

  @Test(.timeLimit(.minutes(1)))
  func onAMacThatListsPlansItStandsOnlyWhileTheListSaysThatClaudeWaitsAndHoldsNoRequest() async throws {
    let plan = try await ShownPlan(listsPlans: true)
    await plan.saysNothing()
    try await plan.list(waiting: ShownPlan.waiting)
    await plan.saysItInTheBar()
    try await plan.list()
    await plan.saysNothing()
    try await plan.list([AnswerSamples.request(1, AnswerSamples.colour)], waiting: ShownPlan.waiting)
    await plan.saysNothing()
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func besideThePlansOwnCardItIsNotThereLiveOrClosed(_ hasWords: Bool) async throws {
    let plan = try await ShownPlan(activity: .awaitingInput, listsPlans: true)
    try await plan.list([PlanSamples.request(1)])
    try #require(await plan.reader.finds(PlanSamples.title) != nil, "\(plan.reader.labels)")
    await plan.saysNothing(buttons: 1)
    if hasWords { plan.app.send(.projects(.chatAnswer(.refusalWordsChanged("Leave it.")))) }
    try await plan.list(waiting: ShownPlan.waiting)
    try #require(await plan.reader.finds("Done") != nil, "\(plan.reader.labels)")
    await plan.saysNothing()
    try await plan.answersALaterSnapshot(.awaitingInput)
    await plan.saysNothing(buttons: 1)
  }
}
