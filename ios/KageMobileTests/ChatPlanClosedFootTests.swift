import Testing
import UIKit

@testable import KageMobileKit

private typealias Words = ApprovalCard

/// Words of a closed plan that need more room than the foot has say so for as long as they do, and what the field of an
/// open one says while an approval is out can be read whole.
@MainActor
@Suite(.serialized)
struct ChatPlanClosedFootTests {
  private nonisolated static let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge
  private static let mine = "Leave the second step out."

  @Test(.timeLimit(.minutes(2)), arguments: PlanEnding.allCases, [UIContentSizeCategory.large, largest])
  func whatBecameOfTheWordsHasAMarkWhereItGoesOnOutOfSight(
    _ ending: PlanEnding, _ size: UIContentSizeCategory
  ) async throws {
    let card = try await ShownCard.withAPlan(PlanSamples.long, size)
    try await card.ends(ending)
    try await card.marksTheWordsThatGoOn(ending.foot, "upright")
  }

  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, largest])
  func theMarkStaysAlsoWhenCopiedTakesRoom(_ size: UIContentSizeCategory) async throws {
    let ending = PlanEnding.untouched.foot
    let card = try await ShownCard.withAPlan(PlanSamples.tidy, size)
    try await card.ends(.untouched)
    try await card.marksTheWordsThatGoOn(ending, "when it closes")
    try await card.chat.tap("Copy")
    try #require(await card.reader.finds("Copied") != nil, "\(card.reader.labels.suffix(10))")
    UIPasteboard.general.items = []
    try await card.marksTheWordsThatGoOn(ending, "after Copy")
    if size == Self.largest, UIDevice.current.userInterfaceIdiom == .phone {
      try await card.foot().expectsTheMarkToStay(ending)
    }
  }

  /// "Check the terminal." is the part that says what to do.
  @Test(
    .timeLimit(.minutes(2)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone },
    arguments: [UIContentSizeCategory.large, largest], [true, false])
  func onItsSideWhatBecameOfAnApprovalHasAMarkWhereItGoesOnOutOfSight(
    _ size: UIContentSizeCategory, _ isInDoubt: Bool
  ) async throws {
    let card = try await ShownCard.approvable(.auto, size)
    try await card.onItsSide {
      try await card.approves()
      await card.hears(isInDoubt ? .failure(KageSSHError.closed) : .success(AnswerSamples.reply(.otherMode)))
      card.app.mac.list(ClaudeRequestList(requests: []))
      try #require(await card.reader.finds("Done") != nil, "\(card.reader.labels.suffix(10))")
      let ending =
        isInDoubt ? "It isn't known whether the approval arrived. Check the terminal." : Words.otherMode
      try await card.marksTheWordsThatGoOn(ending, "\(size.rawValue), in doubt \(isInDoubt)")
      try await card.hearsThatClaudeIsBusy()
      try await card.marksTheWordsThatGoOn(ending, "\(size.rawValue), in doubt \(isInDoubt), Claude works")
      if size == Self.largest { try await card.foot().expectsTheMarkToStay(ending) }
    }
  }

  @Test(
    .timeLimit(.minutes(2)), .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone },
    arguments: UIContentSizeCategory.allSizes)
  func onItsSideTheFieldSaysWholeWhereTheOutcomeStands(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.approvable(.auto, size)
    try await card.onItsSide {
      try await card.approves()
      let words = size.isAccessibilityCategory ? Words.shortEnd : Words.end
      let label = try #require(card.fields.first?.all(UILabel.self).first { $0.text == words }, "\(card.places)")
      let whole = label.intrinsicContentSize.width
      SupaLogger("ChatPlanClosedFootTests").info("\(size.rawValue): \(whole) wide in \(label.bounds.width)")
      #expect(whole <= label.bounds.width + 0.5, "\(whole) wide in \(label.bounds.width)")
    }
  }
}

extension ShownCard {
  fileprivate func foot() async throws -> WrittenIn {
    WrittenIn(window: app.window, box: try await chat.box(), page: app.window.window, keyboard: try ScreenKeyboard())
  }

  fileprivate func marksTheWordsThatGoOn(_ ending: String, _ name: String) async throws {
    await rests()
    let foot = try await foot()
    let words = try #require(foot.element(ending), "\(reader.labels.suffix(10))")
    foot.expectsAMarkOnlyOverSomething(around: words, name)
  }
}
