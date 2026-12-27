import Testing
import UIKit

@testable import KageMobileKit

extension WrittenIn {
  private func picture() throws -> PixelImage {
    let window = window.window
    return try #require(
      PixelImage(size: window.bounds.size, scale: 1) { context in
        UIGraphicsPushContext(context)
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        UIGraphicsPopContext()
      })
  }

  /// Something of the file shows in the title bar over it, or below `bottom`. The cursor blinks in the left half.
  fileprivate func showsTheFileOutsideItsRoom(endingAt bottom: CGFloat) async throws -> Bool {
    let title = try titleBar()
    let pages = try #require(page.all(UINavigationBar.self).last?.delegate as? UINavigationController)
    let file = try #require(pages.topViewController?.view)
    let with = try picture()
    file.isHidden = true
    await window.waits(0.2)
    let without = try picture()
    file.isHidden = false
    await window.waits(0.2)
    let below = CGRect(x: title.midX, y: bottom, width: title.width / 2, height: try room().upperBound - bottom)
    return [title, below].contains { area in
      zip(with.pixels(in: area), without.pixels(in: area)).contains { one, other in
        zip(one, other).contains { abs(Int($0) - Int($1)) > 40 }
      }
    }
  }
}

/// A file that is left no room under what stands above the message box, or by the keyboard.
extension ChatSideGivesWayTests {
  private static let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge

  @Test(.timeLimit(.minutes(2)), arguments: [NamedPage.loading, .failed, .emptyFolder, .notShown, .text, .picture])
  func nothingOfAFileWithoutRoomIsDrawnOutsideIt(_ holding: NamedPage) async throws {
    try await ShownCard.overAFile(Self.largest, holding: holding, waiting: .init(kind: .permission, words: "Bash")) {
      _, written in
      let bar = try written.titleBar()
      await written.write("one\ntwo\nthree\nfour")
      #expect(try await !written.showsTheFileOutsideItsRoom(endingAt: written.box.frameInWindow.minY), "over the keys")

      try await written.putsTheKeyboardAway()
      try #require(await written.window.becomes(within: 3) { written.says("Claude asks") != nil })
      await written.rests()
      #expect(try written.titleBar() == bar)
      let asks = try #require(written.says("Claude asks"))
      let top = asks.scrollViewsAround.first?.frameInWindow.minY ?? asks.accessibilityFrame.minY
      #expect(top >= (try written.room().lowerBound) - 1, "what is told begins at \(top), \(written.places)")
      #expect(try await !written.showsTheFileOutsideItsRoom(endingAt: top), "under what is told")
    }
  }
}
