import OSLog
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

nonisolated enum DraftThatComesBack: Int, CaseIterable {
  /// The box comes back as high as it was while it was empty.
  case oneLine = 1
  case two = 2
  case four = 4
  case forty = 40

  var words: String { (1...rawValue).map { "line \($0)" }.joined(separator: "\n") }
}

/// SwiftUI drops a change it is told of several times in one frame, and says so in the app's own log.
private enum DroppedChanges {
  static func count() throws -> Int {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let words = NSPredicate(format: "composedMessage CONTAINS %@", "tried to update multiple times per frame")
    return try store.getEntries(matching: words).reduce(0) { count, _ in count + 1 }
  }

  @MainActor
  @Observable
  final class Start {
    var isOver = false

    nonisolated deinit {}
  }

  /// Once started, each height it is told makes it higher at once.
  struct Provoked: View {
    let start: Start
    @State private var steps = 0
    @State private var told: CGFloat = 0

    var body: some View {
      Color.clear
        .frame(width: 100, height: 40 + CGFloat(steps) * 10)
        .onGeometryChange(for: CGFloat.self) {
          $0.size.height
        } action: {
          told = $0
        }
        .onChange(of: told) { if start.isOver, steps < 6 { steps += 1 } }
        .onChange(of: start.isOver) { steps += 1 }
    }
  }
}

/// The draft and the reason come back in one step, over a box that was empty until then.
extension ChatSideGivesWayTests {
  @Test(.timeLimit(.minutes(1)))
  func aChangeSwiftUIDropsIsCounted() async throws {
    let before = try DroppedChanges.count()
    let start = DroppedChanges.Start()
    let window = try ShownWindow(DroppedChanges.Provoked(start: start))
    await window.waits(0.3)
    start.isOver = true
    await window.waits(0.5)
    #expect(try DroppedChanges.count() > before)
  }

  @Test(.timeLimit(.minutes(15)), arguments: DraftThatComesBack.allCases)
  func atTheOrdinarySizeAReasonIsInSightAgainAndAgain(_ draft: DraftThatComesBack) async throws {
    let dropped = try DroppedChanges.count()
    for chat in 1...4 {
      try await Self.isRefused(8, times: draft, .large, "chat \(chat)")
    }
    #expect(try DroppedChanges.count() == dropped, "SwiftUI dropped a change")
  }

  @Test(
    .timeLimit(.minutes(5)), arguments: DraftThatComesBack.allCases,
    [
      UIContentSizeCategory.extraLarge, .extraExtraLarge, .extraExtraExtraLarge, .accessibilityExtraExtraExtraLarge,
    ])
  func atEverySizeAReasonIsInSight(_ draft: DraftThatComesBack, _ size: UIContentSizeCategory) async throws {
    let dropped = try DroppedChanges.count()
    try await Self.isRefused(2, times: draft, size, "a chat")
    #expect(try DroppedChanges.count() == dropped, "SwiftUI dropped a change")
  }

  @Test(.timeLimit(.minutes(2)))
  func aReasonIsInSightWhileJapaneseIsStillBeingComposed() async throws {
    let card = try await ShownCard.chat(saying: .working)
    try await card.writesOnItsSide { written in
      await written.write(DraftThatComesBack.four.words)
      try await written.comesBack(card) {
        written.box.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0))
        try #require(written.box.markedTextRange != nil)
      }
      try await written.expectsAReasonInSight("にほん")
    }
  }

  /// In a new chat, and over a file in another new one.
  private static func isRefused(
    _ refusals: Int, times draft: DraftThatComesBack, _ size: UIContentSizeCategory, _ name: String
  ) async throws {
    let refuses = { (card: ShownCard, written: WrittenIn, place: String) async throws in
      for refusal in 1...refusals {
        if !written.keyboard.isUp { try await written.takesTheKeyboard() }
        await written.write(draft.words)
        try #require(await card.app.window.becomes { card.app.state.projects.chatSend.notices.isEmpty })
        try await written.comesBack(card)
        try #require(await card.app.window.becomes { !card.app.state.projects.chatSend.notices.isEmpty })
        try await written.expectsAReasonInSight("\(draft), \(size.rawValue), \(name)\(place), refusal \(refusal)")
        await card.app.clock.advance(by: .milliseconds(700))
      }
    }
    let card = try await ShownCard.chat(saying: .working, size)
    try await card.writesOnItsSide { try await refuses(card, $0, "") }
    try await ShownCard.overAFile(size) { try await refuses($0, $1, ", over a file") }
  }
}

extension WrittenIn {
  /// From its first line, and whole where the keyboard stayed.
  fileprivate func expectsAReasonInSight(_ name: String) async throws {
    _ = await window.becomes(within: 3) { says(Reason.beginning) != nil }
    await rests()
    let about = "\(name), the keyboard is up: \(keyboard.isUp), \(places)"
    guard let reason = says(Reason.beginning) else {
      Issue.record("the reason is nowhere: \(about)")
      return
    }
    let (place, seen) = (reason.accessibilityFrame, inSight(reason))
    #expect(try place.minY >= room().lowerBound - 1 && seen.minY <= place.minY + 1 && seen.height > 0, "\(about)")
    if keyboard.isUp { #expect(try isWhole(reason), "the reason is cut: \(about)") }
  }
}
