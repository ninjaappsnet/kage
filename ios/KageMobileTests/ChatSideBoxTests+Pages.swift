import Testing
import UIKit

@testable import KageMobileKit

extension ChatSideBoxTests {
  /// Over the keyboard nothing is left for the page, whatever it holds and however tall that is.
  @Test(.timeLimit(.minutes(2)), arguments: NamedPage.allCases)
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
}
