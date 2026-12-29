import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

private typealias Words = ApprovalCard

/// The drawn card of a plan that can be approved from the device.
@MainActor
@Suite(.serialized)
struct ChatPlanApproveCardTests {
  private nonisolated static let unshown =
    "Some lines above weren't on the screen yet. Scroll up through them, then back down."
  private nonisolated static let mine = "Leave the second step out."
  private nonisolated static let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
  private nonisolated static let lost = Result<KageSSHOutput, any Error>.failure(KageSSHError.closed)

  private nonisolated static func isPhone() async -> Bool { await UIDevice.current.userInterfaceIdiom == .phone }

  /// An iPad shows all of a plan of 40 lines in two looks, at its start and at its end.
  @Test(.timeLimit(.minutes(2)), arguments: ClaudeModeAfterPlan.allCases)
  func theButtonStandsBelowThePlanUnderWhatItMeansAndGoesOutOnlyFromACardThatWasRead(
    _ mode: ClaudeModeAfterPlan
  ) async throws {
    let steps = 100
    let card = try await ShownCard.approvable(mode, plan: Words.steps(steps))
    let scrolls = [Words.step(steps)] + mode.sentences + [Words.chosen, mode.button]
    try #require(await card.reader.finds(mode.button) != nil, "\(card.reader.labels.suffix(12))")
    #expect(card.order(of: scrolls) == scrolls)
    try await card.jumpsToTheEnd()
    #expect(try card.isWhollyInSight(mode.button) && !card.isOn(mode.button), "on after a jump: \(card.places)")
    #expect(card.hint(of: mode.button) == Self.unshown && card.holds(Self.unshown))
    #expect(try #require(card.frame(Self.unshown)).minY >= #require(card.frame(mode.button)).maxY)
    let foot = [Words.field, "Send Back", Words.place, "Open Terminal"]
    #expect(card.reader.labels.filter(foot.contains) == foot, "\(card.reader.labels.suffix(12))")
    #expect(!card.holds(Words.terminal) && !card.holds(Words.changed))
    for other in ClaudeModeAfterPlan.allCases where other != mode { #expect(!card.holds(other.button)) }
    try await card.isReadToTheEnd()
    #expect(card.isOn(mode.button) && !card.holds(Self.unshown), "off after it was read: \(card.places)")
    try await card.chat.tap(mode.button)
    try #require(await card.chat.goesOut())
    #expect(card.app.typing.answered.map(\.answer.mode) == [mode])
  }

  /// The button counts only while all of it is in the card's room.
  @Test(.timeLimit(.minutes(1)), arguments: ClaudeModeAfterPlan.allCases, UIContentSizeCategory.allSizes)
  func atTheEndOfTheCardTheWholeButtonIsInSightAtEveryTextSize(
    _ mode: ClaudeModeAfterPlan, _ size: UIContentSizeCategory
  ) async throws {
    let card = try await ShownCard.approvable(mode, size)
    try await card.endsWithTheButton(mode)
  }

  @Test(
    .timeLimit(.minutes(1)), .enabled("a phone") { await isPhone() }, arguments: ClaudeModeAfterPlan.allCases,
    UIContentSizeCategory.allSizes)
  func alsoOnAPhoneOnItsSide(_ mode: ClaudeModeAfterPlan, _ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.approvable(mode, size)
    try await card.onItsSide {
      await card.rests()
      try await card.endsWithTheButton(mode)
    }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [String(repeating: "of one line only ", count: 295), PlanSamples.longest, "Read the file."])
  func theLongestTheWidestAndTheShortestPlan(_ plan: String) async throws {
    let card = try await ShownCard.approvable(plan: plan)
    let isWhollyInSight = card.isAtItsEnd
    try await card.jumpsToTheEnd()
    let button = ClaudeModeAfterPlan.auto.button
    #expect(card.isOn(button) == isWhollyInSight, "\(card.places)")
    try await card.isReadToTheEnd()
    #expect(card.isOn(button), "\(card.places)")
  }

  @Test(.timeLimit(.minutes(2)))
  func wordsInTheFieldTurnTheButtonOffSayWhyAndMoveNothing() async throws {
    let card = try await ShownCard.approvable()
    let button = ClaudeModeAfterPlan.auto.button
    try await card.isReadToTheEnd()
    try #require(card.isOn(button), "\(card.places)")
    let (before, offset) = (card.frame(button), try card.offset())
    card.app.send(.projects(.chatAnswer(.refusalWordsChanged(Self.mine))))
    try #require(await card.app.window.becomes { card.holds(Words.wordsStand) }, "\(card.reader.labels.suffix(12))")
    await card.rests()
    #expect(!card.isOn(button) && card.hint(of: button) == Words.wordsStand)
    #expect(try card.frame(button) == before && card.offset() == offset, "typing moved the button")
    #expect(try #require(card.frame(Words.wordsStand)).minY >= #require(before).maxY)
    #expect(card.isOn("Send Back"))
    card.app.send(.projects(.chatAnswer(.refusalWordsChanged(""))))
    try #require(await card.app.window.becomes { !card.holds(Words.wordsStand) })
    #expect(!card.isOn(button), "on in the moment the words were cleared")
    #expect(try card.frame(button) == before && card.offset() == offset, "clearing moved the button")
    await card.settlesAgain()
    #expect(card.isOn(button), "\(card.places)")
  }

  @Test(.timeLimit(.minutes(2)))
  func anotherModeIsSaidNamedAndHasToBeReadBeforeItsButtonTurnsOn() async throws {
    let card = try await ShownCard.approvable(.alwaysAsks)
    try await card.isReadToTheEnd()
    try #require(card.isOn(ClaudeModeAfterPlan.alwaysAsks.button), "\(card.places)")
    try await card.list([PlanSamples.approvable(.changesFiles, 1, Words.plan)])
    let (mode, before) = (ClaudeModeAfterPlan.changesFiles, ClaudeModeAfterPlan.alwaysAsks)
    try #require(await card.reader.finds(mode.button) != nil, "\(card.reader.labels.suffix(12))")
    let scrolls = [Words.lastLine, Words.changed] + mode.sentences + [Words.chosen, mode.button]
    #expect(card.order(of: scrolls) == scrolls)
    #expect(!card.holds(before.button) && !card.holds(before.sentences))
    try await card.isReadToTheEnd()
    #expect(card.isOn(mode.button), "\(card.places)")
    try await card.chat.tap(mode.button)
    try #require(await card.chat.goesOut())
    #expect(card.app.typing.answered.map(\.answer.mode) == [mode])
  }

  /// The sentences of the two modes are as high as each other, so only their words tell them apart.
  @Test(.timeLimit(.minutes(2)))
  func aSentenceOfTheSameHeightCountsAsUnread() async throws {
    let card = try await ShownCard.approvable(.alwaysAsks)
    let height = { (mode: ClaudeModeAfterPlan) in card.frame(mode.sentences[0])?.height }
    let first = try #require(height(.alwaysAsks))
    try await card.list([PlanSamples.approvable(.changesFiles, 1, Words.plan)])
    try #require(await card.reader.finds(ClaudeModeAfterPlan.changesFiles.button) != nil)
    try #require(height(.changesFiles) == first, "\(String(describing: height(.changesFiles))), not \(first)")
    try await card.isReadToTheEnd()
    try card.scrollToTheTop()
    await card.rests()
    try #require(card.lines?.isAllShown == true)
    try await card.list([PlanSamples.approvable(.alwaysAsks, 1, Words.plan)])
    try #require(await card.reader.finds(ClaudeModeAfterPlan.alwaysAsks.button) != nil)
    await card.rests()
    #expect(card.lines?.isAllShown == false, "the sentence of another mode counts as read")
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["2.1.360", nil], [UIContentSizeCategory.large, largest])
  func onAVersionThatWasNotTriedTheCardHasSendBackAloneAndSaysWhy(
    _ version: String?, _ size: UIContentSizeCategory
  ) async throws {
    let untried = PlanSamples.request(1, Words.plan, approval: .untried(version: version))
    let card = try await ShownCard.drawn(untried, size)
    #expect(card.holds(Words.untried(version)), "\(card.reader.labels.suffix(12))")
    #expect(!card.reader.labels.contains { $0.contains("Approve ·") } && !card.holds(Words.chosen))
    #expect(!card.holds(Words.place) && !card.holds(Words.terminal))
    #expect(card.reader.all("Open Terminal").count == 1 && card.holds("Send Back"))
    #expect(card.reader.all(Words.untried(version)).count == (size == Self.largest ? 2 : 1))
    if size == Self.largest { try await card.saysAtTheEnd(Words.untried(version)) }
    try await card.list([PlanSamples.approvable(.auto, 1, Words.plan)])
    try #require(await card.reader.finds(ClaudeModeAfterPlan.auto.button) != nil)
    #expect(card.holds(Words.changed) && card.holds(Words.place) && !card.holds(Words.untried(version)))
    try await card.list([untried])
    #expect(await card.app.window.becomes { !card.holds(ClaudeModeAfterPlan.auto.button) })
    #expect(card.holds(Words.untried(version)) && !card.holds(Words.changed), "\(card.reader.labels.suffix(12))")
  }

  /// There the reason stands under the title, which is out of sight at the end of the plan.
  @Test(.timeLimit(.minutes(2)), .enabled("a phone") { await isPhone() })
  func onItsSideTheEndOfThePlanSaysWhyThereIsNoButton() async throws {
    let words = Words.untried("2.1.360")
    let card = try await ShownCard.drawn(PlanSamples.request(1, Words.plan, approval: .untried(version: "2.1.360")))
    try await card.onItsSide {
      await card.rests()
      try await card.saysAtTheEnd(words)
      card.app.mac.list(ClaudeRequestList(requests: []))
      try #require(await card.reader.finds("Done") != nil)
      #expect(!card.holds(words), "a closed card says it")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, largest])
  func whatBecameOfTheApprovalStandsWhereTheButtonStoodAndTheFootKeepsItsHeight(
    _ size: UIContentSizeCategory
  ) async throws {
    let mode = ClaudeModeAfterPlan.auto
    let card = try await ShownCard.approvable(mode, size)
    try await card.bringsTheButtonIntoSight(mode)
    let room = try card.seen()
    try await card.chat.tap(mode.button)
    try #require(await card.chat.goesOut())
    await card.rests()
    #expect(card.holds("Sending…") && !card.holds(mode.button), "\(card.reader.labels.suffix(12))")
    try card.isHeldInTheFoot(room, "sending")
    await card.hears(Self.lost)
    try card.isHeldInTheFoot(room, "in doubt")
    let scrolls = [Words.lastLine] + mode.sentences + [Words.unknown, Words.again(mode), "Send Again"]
    #expect(card.order(of: scrolls) == scrolls, "\(card.reader.labels.suffix(12))")
    #expect(card.reader.all("Send Again").count == 1)
    #expect(try card.labels(below: "Send Again").isEmpty, "\(card.reader.labels.suffix(12))")
    try await card.jumpsToTheEnd()
    #expect(card.isOn("Send Again"), "\(card.places)")
    try await card.chat.tap("Send Again")
    try #require(await card.app.window.becomes { card.app.typing.runsInFlight == 1 })
    #expect(card.app.typing.answered.map(\.answer.mode) == [mode, mode])
    await card.hears(.success(AnswerSamples.reply(.sent)))
    #expect(card.holds(mode.sent) && !card.holds("Send Again"), "\(card.reader.labels.suffix(12))")
    try card.isHeldInTheFoot(room, "sent")
  }

  /// The Mac's choice may change while nobody knows whether the tap arrived.
  @Test(.timeLimit(.minutes(2)))
  func sendAgainKeepsNamingTheModeOfItsTap() async throws {
    let card = try await ShownCard.approvable(.auto)
    try await card.approves(.auto)
    try await card.list([PlanSamples.approvable(.alwaysAsks, 1, Words.plan)])
    await card.hears(Self.lost)
    #expect(card.holds(ClaudeModeAfterPlan.auto.sentences) && card.holds(Words.again(.auto)))
    for words in ClaudeModeAfterPlan.alwaysAsks.sentences + [Words.changed, Words.chosen, "Approve · Always Ask"] {
      #expect(!card.holds(words), "\(words) stands beside a tap with another mode")
    }
    try await card.isReadToTheEnd()
    try await card.chat.tap("Send Again")
    try #require(await card.app.window.becomes { card.app.typing.runsInFlight == 1 })
    await card.hears(.success(AnswerSamples.reply(.otherMode)))
    #expect(card.holds(ClaudeModeAfterPlan.alwaysAsks.sentences + [Words.otherMode, Words.changed]))
    #expect(card.app.typing.answered.map(\.answer.mode) == [.auto, .auto])
  }

  @Test(.timeLimit(.minutes(2)), arguments: [ClaudeAnswerReply.refused, .otherMode, .changed])
  func whenNothingWasApprovedTheCardSaysItAboveTheButton(_ reply: ClaudeAnswerReply) async throws {
    let card = try await ShownCard.approvable(.auto)
    try await card.approves(.auto)
    await card.hears(.success(AnswerSamples.reply(reply)))
    let words = [
      ClaudeAnswerReply.refused: "Nothing was approved.", .otherMode: Words.otherMode,
      .changed: "Nothing was approved: the plan changed. Answer in the terminal.",
    ][reply]
    let said = try #require(words)
    let button = ClaudeModeAfterPlan.auto.button
    #expect(card.reader.all(said).count == 1, "\(card.reader.labels.suffix(12))")
    #expect(card.holds(button) == (reply != .changed))
    if reply != .changed { #expect(card.order(of: [Words.chosen, said, button]) == [Words.chosen, said, button]) }
    card.app.mac.list(ClaudeRequestList(requests: []))
    try #require(await card.reader.finds("Done") != nil)
    #expect(card.holds(reply == .refused ? said + " Claude no longer asks this." : said))
    #expect(!card.holds(button) && !card.holds(ClaudeModeAfterPlan.auto.sentences))
  }

  @Test(.timeLimit(.minutes(2)))
  func whatKageSaysAboutTheModeAreRowsThatHaveToBeShown() async throws {
    let card = try await ShownCard.approvable(.alwaysAsks)
    try await card.list([PlanSamples.approvable(.auto, 1, Words.plan)])
    try #require(await card.reader.finds(ClaudeModeAfterPlan.auto.button) != nil, "\(card.reader.labels.suffix(12))")
    await card.rests()
    let content = try #require(card.app.window.first(CardLinesView.Content.self))
    let rows = try #require(content.lines).rows.map(\.span)
    for words in ClaudeModeAfterPlan.auto.sentences + [Words.changed, Words.chosen] {
      let place = content.convert(try #require(card.frame(words)), from: nil)
      #expect(rows.contains { abs($0.top - place.minY) < 1 && abs($0.bottom - place.maxY) < 1 }, "\(words)")
    }
  }

  /// On the lowest room the app knows, something in sight tells of the tap in every frame.
  @Test(
    .timeLimit(.minutes(3)), .enabled("a phone") { await isPhone() }, arguments: [UIContentSizeCategory.large, largest])
  func onItsSideSomethingInSightTellsOfTheTapAtEveryMoment(_ size: UIContentSizeCategory) async throws {
    let mode = ClaudeModeAfterPlan.auto
    let card = try await ShownCard.approvable(mode, size)
    try await card.onItsSide {
      try await card.bringsTheButtonIntoSight(mode)
      try await card.chat.tap(mode.button)
      let told = SightOfTheTap(card, [Words.end, "Sending…", Words.unknown, Words.again(mode), "Send Again"])
      try #require(await card.chat.goesOut())
      await told.watches(for: 1)
      try await card.claudeGoesOn()
      await told.watches(for: 1)
      card.app.typing.answerRun(Self.lost)
      await told.watches(for: 2)
      #expect(told.silent.isEmpty, "\(told.silent.count) of \(told.frames) frames, first \(told.silent.first ?? "")")
      card.app.mac.list(ClaudeRequestList(requests: []))
      try #require(await card.reader.finds("Done") != nil)
      #expect(try card.isBetweenTheBars("It isn't known whether the approval arrived. Check the terminal."))
      try await card.claudeGoesOn()
      try card.endingCanBeRead(size)
    }
  }

  @Test
  func onlyTheButtonThatNamesTheModeApproves() throws {
    let sources = try AppSources.all()
    let uses = sources.compactMapValues { text in
      let count = text.split(separator: "\n").count { $0.contains(".approveTapped") }
      return count == 0 ? nil : count
    }
    #expect(uses == ["PlanApproveButton.swift": 1, "ChatAnswerPresenter.swift": 1, "CardRoom.swift": 1])
    #expect(sources["PlanApproveButton.swift"]?.contains("send(.approveTapped(") == true)
  }
}

extension ShownCard {
  fileprivate func endsWithTheButton(_ mode: ClaudeModeAfterPlan) async throws {
    try await bringsTheButtonIntoSight(mode)
    let places = "\(String(describing: frame(mode.button))), \(places)"
    #expect(try isWhollyInSight(mode.button), "cut, \(places)")
    #expect(isOn(mode.button), "off, \(places)")
  }

  fileprivate func saysAtTheEnd(_ words: String) async throws {
    try await jumpsToTheEnd()
    let said = try labels(below: ApprovalCard.lastLine)
    #expect(said.count { $0 == words } == 1, "\(said)")
  }

  /// The line that says so takes room from the closed card.
  fileprivate func claudeGoesOn() async throws {
    for _ in 0..<3 where app.mac.asksInFlight == 0 { await app.clock.advance(by: ConnectionPulse.interval) }
    try #require(await app.window.becomes { app.mac.asksInFlight == 1 })
    app.mac.answer(.success(MacSnapshot.withApprovals(.busy).answer))
    let isSaid = await app.window.becomes { reader.labels.contains { $0.hasSuffix("Claude is working…") } }
    try #require(isSaid, "\(reader.labels.suffix(8))")
    _ = await app.window.becomes(within: 0.5) { false }
  }

  /// At least a whole line of what became of the tap is on the screen, with Done. Where not all of it fits, it scrolls.
  fileprivate func endingCanBeRead(_ size: UIContentSizeCategory) throws {
    let line = UIFont.preferredFont(
      forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: size)
    ).lineHeight
    let foot = app.window.window.all(UIScrollView.self)
      .filter { !($0 is UICollectionView) && !($0 is UITextView) }
      .dropFirst().first
    if let foot { #expect(foot.bounds.height >= line, "a line is \(line), there are \(foot.bounds.height)") }
    #expect(try isBetweenTheBars("Done"))
  }

  fileprivate func isHeldInTheFoot(_ room: CGRect, _ moment: String) throws {
    #expect(try abs(seen().height - room.height) < 1, "\(moment): the foot has another height, \(places)")
    #expect(!isOn("Send Back") && holds("Send Back"), "\(moment): Send Back is on or gone")
    #expect(hint(of: "Send Back") == ApprovalCard.end, "\(moment): \(hint(of: "Send Back") ?? "no hint")")
    #expect(prompt == ApprovalCard.end, "\(moment): \(prompt ?? "no prompt")")
    #expect(holds(ApprovalCard.outcome) && !holds(ApprovalCard.place), "\(moment): \(reader.labels.suffix(12))")
  }

  /// What the empty field of the card says in it.
  fileprivate var prompt: String? {
    fields.first.flatMap { field in
      field.accessibilityValue ?? field.all(UILabel.self).compactMap(\.text).first
    }
  }
}

/// Which frames showed none of the words that tell of a tap.
@MainActor
private final class SightOfTheTap {
  private let card: ShownCard
  private let words: [String]
  private(set) var frames = 0
  private(set) var silent: [String] = []

  init(_ card: ShownCard, _ words: [String]) { (self.card, self.words) = (card, words) }

  nonisolated deinit {}

  func watches(for seconds: Double) async {
    _ = await card.app.window.becomes(within: seconds) {
      frames += 1
      if !tells { silent.append("\(frames): \(card.reader.labels.suffix(8)), \(card.places)") }
      return false
    }
  }

  /// A row of one of the words is in sight, or the field says where they are.
  private var tells: Bool {
    guard let seen = try? card.seen() else { return false }
    if card.prompt == ApprovalCard.end, (try? card.isBetweenTheBars(ApprovalCard.field)) == true { return true }
    return words.contains { word in
      card.frame(word).map { $0.intersection(seen).height >= min($0.height, 20) } == true
    }
  }
}
