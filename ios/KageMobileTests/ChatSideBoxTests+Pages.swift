import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension ChatSideBoxTests {
  /// Over the keyboard nothing is left for the page, whatever it holds and however tall that is.
  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: NamedPage.allCases)
  func whatAFilesPageHoldsMovesNeitherTheBoxNorItsLine(_ page: NamedPage) async throws {
    try await ShownCard.overAFile(.accessibilityExtraExtraExtraLarge, holding: page) { card, written in
      for size in [UIContentSizeCategory.accessibilityExtraExtraExtraLarge, .extraExtraExtraLarge, .large] {
        card.use(size)
        for draft in [DraftOnItsSide.oneLine, .fourLines] {
          await written.write(draft.words)
          try written.expectsAllInSight("\(page), \(size.rawValue), \(draft)")
        }
      }
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [10, 100, 1000] as [CGFloat])
  func aTitleEndsWhereItEndsHoweverTallThePageUnderItIs(_ height: CGFloat) async throws {
    var end: CGFloat?
    let page = VStack(spacing: 0) {
      Color.clear.frame(height: 78)
      Color.clear.frame(height: height).tellsWhereItsTitleEnds()
      Color.clear.frame(height: 700)
    }
    let window = try ShownWindow(page.environment(\.titleEnds) { end = $0 }.frame(height: 874).ignoresSafeArea())
    await window.standsStill { [end ?? -1] }
    #expect(end == 78)
  }
}
