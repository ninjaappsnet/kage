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

  /// Something of the file shows in the title bar over it, or below `bottom`. The cursor would blink meanwhile.
  /// A video's black lies under the title bar too, and nothing else of it may.
  func showsTheFileOutsideItsRoom(endingAt bottom: CGFloat, isAVideo: Bool = false) async throws -> Bool {
    let cursor = box.tintColor
    box.tintColor = .clear
    defer { box.tintColor = cursor }
    let title = try titleBar()
    let pages = try #require(page.all(UINavigationBar.self).last?.delegate as? UINavigationController)
    let file = try #require(pages.topViewController?.view)
    let with = try picture()
    file.isHidden = true
    await window.waits(0.2)
    let without = try picture()
    file.isHidden = false
    await window.waits(0.2)
    let below = CGRect(x: title.minX, y: bottom, width: title.width, height: try room().upperBound - bottom)
    if isAVideo {
      let foot = with.pixels(in: CGRect(x: title.minX, y: title.maxY - 8, width: title.width, height: 8))
      let ground = try #require(foot.first)
      if foot.contains(where: { zip($0, ground).contains { abs(Int($0) - Int($1)) > 40 } }) { return true }
    }
    return (isAVideo ? [below] : [title, below]).contains { area in
      zip(with.pixels(in: area), without.pixels(in: area)).contains { one, other in
        zip(one, other).contains { abs(Int($0) - Int($1)) > 40 }
      }
    }
  }
}

/// A file that is left no room under what stands above the message box, or by the keyboard.
extension ChatSideGivesWayTests {
  private static let largest = UIContentSizeCategory.accessibilityExtraExtraExtraLarge

  @Test(
    .timeLimit(.minutes(2)), .onAPhone,
    arguments: [NamedPage.loading, .failed, .emptyFolder, .notShown, .text, .picture])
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
