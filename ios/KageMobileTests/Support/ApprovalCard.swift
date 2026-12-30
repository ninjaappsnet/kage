import Testing
import UIKit

@testable import KageMobileKit

/// What the card of a plan that can be approved says, written out.
extension ClaudeModeAfterPlan {
  nonisolated var button: String {
    switch self {
    case .alwaysAsks: "Approve · Always Ask"
    case .changesFiles: "Approve · File Changes"
    case .auto: "Approve · Auto Mode"
    }
  }

  nonisolated var sentences: [String] {
    switch self {
    case .alwaysAsks:
      [
        "Claude leaves plan mode and starts. It asks before it changes a file or runs a command, except for commands "
          + "that only read and what your Claude settings on the Mac allow."
      ]
    case .changesFiles:
      [
        "Claude leaves plan mode and starts. It creates, changes, moves and deletes files in the project without "
          + "asking. For other commands it asks, in the terminal on the Mac."
      ]
    case .auto:
      [
        "Claude leaves plan mode and starts. It changes files, runs commands and pushes to the repository, its default "
          + "branch too, without asking you. Claude Code's own check can be wrong.",
        "If auto mode isn't available in that tab, Claude goes on without it and may ask you first.",
      ]
    }
  }

  nonisolated var sent: String {
    switch self {
    case .alwaysAsks: "Sent to Claude. Kage asked it to always ask."
    case .changesFiles: "Sent to Claude. Kage asked it to change files without asking."
    case .auto: "Sent to Claude. Kage asked it to go on in auto mode."
    }
  }
}

nonisolated enum ApprovalCard {
  static let chosen = "Chosen on the Mac, in Settings, iPhone & iPad."
  static let changed = "The mode was changed on the Mac. The button now names the new one."
  static let place = "The button to approve stands below the plan's last line."
  static let outcome = "The outcome stands below the plan's last line."
  static let terminal = "To approve the plan, use the terminal: that also decides what Claude may do without asking."
  static let wordsStand = "Your words go with Send Back. Clear them to approve the plan."
  static let end = "See the end of the plan"
  /// In the field at the largest texts on a phone on its side.
  static let shortEnd = "See plan's end"
  static let unknown = "It isn't known whether the approval arrived. Check the terminal, or send it again."
  static let otherMode = "Nothing was approved: the mode was changed on the Mac."
  static let field = "Tell Claude what to change"

  static func again(_ mode: ClaudeModeAfterPlan) -> String { "It goes out again as you tapped it: \(mode.button)." }

  static func untried(_ version: String?) -> String {
    let name = version.map { "Claude Code \($0)" } ?? "this Claude Code"
    return "Approve this plan in the terminal. Kage wasn't tried with \(name) for this."
  }

  /// A plan that is taller than its card at every text size.
  static let plan = steps(40)
  static let lastLine = step(40)

  static func steps(_ count: Int) -> String { (1...count).map(step).joined(separator: "\n") }

  static func step(_ number: Int) -> String { "- step \(number) of a made-up plan that is long enough to wrap" }
}

extension ShownCard {
  static func approvable(
    _ mode: ClaudeModeAfterPlan = .auto, _ size: UIContentSizeCategory = .large, plan: String = ApprovalCard.plan
  ) async throws -> ShownCard {
    try await drawn(PlanSamples.approvable(mode, 1, plan), size)
  }

  static func drawn(_ request: ClaudeRequest, _ size: UIContentSizeCategory = .large) async throws -> ShownCard {
    let card = try await ShownCard(answering: .withApprovals())
    try card.fillsTheScreen()
    card.use(size)
    try await card.list([request])
    try #require(await card.app.window.becomes { card.allowing?.view != nil }, "\(card.places)")
    _ = try await card.chat.box()
    await card.rests()
    return card
  }

  func jumpsToTheEnd() async throws {
    try scrollToTheEnd()
    await rests()
    await settlesAgain()
  }

  func isReadToTheEnd() async throws {
    try await readsDown()
    await rests()
    try scrollToTheEnd()
    await rests()
    await settlesAgain()
  }

  /// Where the last lines and the empty place for the words about lines come into sight together, the button stands
  /// above that place until a finger scrolls back to it.
  func bringsTheButtonIntoSight(_ mode: ClaudeModeAfterPlan) async throws {
    try await isReadToTheEnd()
    guard let button = frame(mode.button), try button.minY < seen().minY else { return }
    try scroll(by: button.minY - seen().minY)
    await rests()
    await settlesAgain()
  }

  /// The plan was read to its end and approved. Kage hasn't answered yet.
  func approves(_ mode: ClaudeModeAfterPlan = .auto) async throws {
    try await bringsTheButtonIntoSight(mode)
    try await chat.tap(mode.button)
    try #require(await chat.goesOut())
    await rests()
  }

  func hears(_ reply: Result<KageSSHOutput, any Error>) async {
    app.typing.answerRun(reply)
    await passes()
    await rests()
  }

  func holds(_ words: String) -> Bool { reader.element(words) != nil }

  func holds(_ words: [String]) -> Bool { words.allSatisfy(holds) }

  func hint(of label: String) -> String? { reader.element(label)?.accessibilityHint }

  /// Its whole frame is in the part of the card that is scrolled into sight.
  func isWhollyInSight(_ label: String) throws -> Bool {
    guard let frame = frame(label) else { return false }
    return try seen().insetBy(dx: -1, dy: -1).contains(frame)
  }

  /// The labels of what scrolls and stands below this one.
  func labels(below label: String) throws -> [String] {
    let (edge, end) = try (#require(frame(label)).maxY, seen().maxY)
    return AccessibilityClient.elements(in: app.window.window).compactMap { element in
      let frame = element.accessibilityFrame
      guard frame.minY >= edge - 1, frame.minY < end - 1, !(element is ComposeTextView) else { return nil }
      return element.accessibilityLabel
    }
  }
}
