import Testing
import UIKit

@testable import KageMobileKit

nonisolated enum NoticeOverContents: CaseIterable {
  case connectionLost
  case refreshFailed

  /// How the notice begins. Over a video nothing says "Not live".
  func words(over page: NamedPage) -> String {
    switch self {
    case .connectionLost: page.isVideo ? "The Mac closed the connection." : "Not live."
    case .refreshFailed: page.isVideo ? "The Mac is busy." : "Not live."
    }
  }

  @MainActor
  func comes(_ card: ShownCard) async throws {
    let files = card.app.mac.namedFiles
    switch self {
    case .connectionLost: card.app.mac.end()
    case .refreshFailed:
      let before = files.asks.count
      let refresh = { files.asks.indices.dropFirst(before).first { files.asks[$0].isStat } }
      files.serve(nil)
      card.app.send(.projects(.named(.presented(.refreshed))))
      _ = await card.app.window.becomes { refresh() != nil }
      let asked = try #require(refresh())
      files.answer(asked, .failure(MacFilesProblem.refused(exitStatus: 1, reason: "The Mac is busy.")))
    }
  }
}

extension ScriptedFiles.Ask {
  fileprivate var isStat: Bool {
    if case .stat = self { true } else { false }
  }
}

/// What a file's page says over its contents scrolls where the page has no room for it, and stays inside the page.
extension ChatSideGivesWayTests {
  @Test(.timeLimit(.minutes(8)), .onAPhone, arguments: NamedPage.withContents, NoticeOverContents.allCases)
  func aNoticeOverAFilesContentsStaysInItsPage(_ page: NamedPage, _ notice: NoticeOverContents) async throws {
    for size in Reason.sizes {
      try await ShownCard.overAFile(size, holding: page) { card, written in
        let bar = try written.titleBar()
        try await notice.comes(card)
        let words = notice.words(over: page)
        for draft in ["Shorter, please", "one\ntwo\nthree\nfour"] {
          let name = "\(size.rawValue), \(draft.split(separator: "\n").count) lines"
          try await written.takesTheKeyboard()
          await written.write(draft)
          try await written.expectsTheNotice(words, over: page, under: bar, size, "\(name), over the keys")
          try await written.putsTheKeyboardAway()
          try await written.expectsTheNotice(words, over: page, under: bar, size, "\(name), the keyboard away")
        }
      }
    }
  }

  /// A page's own words over its contents, and a wheel, are held to its room as well.
  @Test(.timeLimit(.minutes(3)), .onAPhone, arguments: [NamedPage.longMarkdown, .videoThatLoads])
  func whatAPageDrawsOverItsContentsStaysInItsPage(_ page: NamedPage) async throws {
    for size in Reason.sizes {
      try await ShownCard.overAFile(size, holding: page) { _, written in
        let bar = try written.titleBar()
        for draft in ["Shorter, please", "one\ntwo\nthree\nfour"] {
          try await written.takesTheKeyboard()
          await written.write(draft)
          try await written.expectsItsRoom(page, under: bar, "\(size.rawValue), \(draft), over the keys")
          try await written.putsTheKeyboardAway()
          try await written.expectsItsRoom(page, under: bar, "\(size.rawValue), \(draft), the keyboard away")
        }
      }
    }
  }
}

extension WrittenIn {
  private var endOfThePage: CGFloat { box.frameInWindow.minY }

  fileprivate func expectsItsRoom(_ file: NamedPage, under bar: CGRect, _ name: String) async throws {
    await rests()
    let barNow = try titleBar()
    #expect(barNow == bar, "\(name): the title bar is at \(barNow)")
    let isOutside = try await showsTheFileOutsideItsRoom(endingAt: endOfThePage, isAVideo: file.isVideo)
    #expect(!isOutside, "\(name): it is drawn outside, \(places)")
  }

  /// Whole, or from its first line with the mark. Where not even a line has room, nothing of it is outside the page.
  fileprivate func expectsTheNotice(
    _ words: String, over file: NamedPage, under bar: CGRect, _ size: UIContentSizeCategory, _ name: String
  ) async throws {
    _ = await window.becomes(within: 3) { says(words) != nil }
    try await expectsItsRoom(file, under: bar, name)
    let line = UIFont.preferredFont(
      forTextStyle: .callout, compatibleWith: UITraitCollection(preferredContentSizeCategory: size)
    ).lineHeight
    guard endOfThePage - bar.maxY >= line + 16 else { return }
    let notice = try #require(says(words), "\(name): nothing says it")
    let button = element("Try Again")
    let (place, seen) = (notice.accessibilityFrame, inSight(notice))
    #expect(place.minY >= bar.maxY - 1 && seen.minY <= place.minY + 1, "\(name): it begins at \(place), \(places)")
    #expect(seen.height >= min(line, place.height) - 1, "\(name): \(seen.height) of a line of \(line)")
    if try isWhole(notice), try button == nil || isWhole(button), place.maxY <= endOfThePage + 1 {
      return expectsAMarkOnlyOverSomething(around: notice, name)
    }
    let scroll = try #require(scroll(cutting: notice), "\(name): no finger can scroll it")
    await expectsTheMarks(scroll, from: place.minY - scroll.shown.minY, line, name)
  }
}
