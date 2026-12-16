import SwiftUI
import Testing
import UIKit.UIGestureRecognizerSubclass

@testable import KageMobileKit

extension TerminalRenderTests {
  private static func layout(_ zoom: TerminalZoom, columns: Int = 200, width: CGFloat = 402) -> TerminalLayout {
    zoom.layout(columns: columns, width: width, displayScale: 3, largestFontSize: 17)
  }

  @Test
  func pinchingMakesTheTextLargerUpToTheBodySizeAndNeverSmallerThanFitting() {
    let fitted = Self.layout(TerminalZoom())
    #expect(abs(fitted.cell.width * 200 - 402) < 0.01)

    let twice = TerminalZoom().pinched(by: 2, from: fitted, fitting: fitted)
    #expect(abs(Self.layout(twice).fontSize - fitted.fontSize * 2) < 0.01)
    let pixels = Self.layout(twice).cell.height * 3
    #expect(abs(pixels - pixels.rounded()) < 0.001)
    let tenTimes = twice.pinched(by: 10, from: Self.layout(twice), fitting: fitted)
    #expect(Self.layout(tenTimes).fontSize == 17)

    let back = twice.pinched(by: 0.2, from: Self.layout(twice), fitting: fitted)
    #expect(back == TerminalZoom())
    #expect(Self.layout(back) == fitted)
  }

  @Test
  func aSessionThatFitsAtTheBodySizeHasNothingToZoom() {
    let fitted = Self.layout(TerminalZoom(), columns: 80, width: 1032)
    #expect(fitted.fontSize == 17)
    let pinched = TerminalZoom().pinched(by: 4, from: fitted, fitting: fitted)
    #expect(Self.layout(pinched, columns: 80, width: 1032) == fitted)
  }

  @Test
  func theTextSizeStaysWhenTheSessionOrTheViewGetsAnotherWidthButNeverLeavesItsWidthUnused() {
    let fitted = Self.layout(TerminalZoom())
    let zoom = TerminalZoom().pinched(by: 2, from: fitted, fitting: fitted)
    #expect(Self.layout(zoom, columns: 150).fontSize == Self.layout(zoom).fontSize)
    #expect(Self.layout(zoom, width: 1032) == Self.layout(TerminalZoom(), width: 1032))
  }

  @Test
  func thePointBetweenTheFingersStaysWhereItIs() {
    let (old, new) = (CGSize(width: 2, height: 5), CGSize(width: 6, height: 12))
    let point = CGPoint(x: 100, y: 300)
    let offset = TerminalZoom.offset(CGPoint(x: 20, y: 700), keeping: point, from: old, to: new)
    #expect((offset.x + point.x) / new.width == (20 + point.x) / old.width)
    #expect((offset.y + point.y) / new.height == (700 + point.y) / old.height)
  }

  @Test @MainActor
  func aZoomedSessionScrollsSidewaysAndADoubleTapFitsItAgain() async throws {
    let shown = try ShownTerminal(rows: 60, columns: 200)
    shown.screen.apply(.output(Data("\u{1B}[?25l\u{1B}[5;151H\u{1B}[48;2;10;200;30m \u{1B}[0m".utf8)))
    #expect(await shown.showsColour(10, 200, 30, row: 4, column: 150))
    let fittedWidth = shown.cell.width
    #expect(shown.scrollView.contentSize.width == shown.scrollView.bounds.width)

    let point = CGPoint(x: 150.5 * fittedWidth, y: 200)
    shown.scrollView.zoom(by: 3, at: point)
    shown.drawNow()
    let cell = shown.cell
    #expect(abs(cell.width - fittedWidth * 3) < 0.01)
    #expect(abs(shown.scrollView.contentSize.width - 200 * cell.width) < 0.01)
    let held = (shown.scrollView.contentOffset.x + point.x) / cell.width
    #expect(abs(held - 150.5) < 0.2, "the column under the fingers moved to \(held)")
    #expect(shown.isColour(10, 200, 30, row: 4, column: 150))
    #expect(shown.isStandardBackground(row: 4, column: 149))
    #expect(shown.isStandardBackground(row: 4, column: 151))

    shown.scrollView.contentOffset.x = shown.scrollView.contentSize.width - shown.scrollView.bounds.width
    shown.drawNow()
    shown.screen.apply(.output(Data("\u{1B}[6;200H\u{1B}[48;2;200;10;30m \u{1B}[0m".utf8)))
    shown.drawNow()
    #expect(shown.isColour(200, 10, 30, row: 5, column: 199), "the last column can't be reached")

    shown.scrollView.fitWidth()
    shown.drawNow()
    #expect(shown.cell.width == fittedWidth)
    #expect(shown.scrollView.contentOffset.x == 0)
    #expect(shown.scrollView.contentSize.width == shown.scrollView.bounds.width)
    #expect(shown.isColour(10, 200, 30, row: 4, column: 150))
  }

  @Test @MainActor
  func pinchingZoomsAndADoubleTapGoesBack() async throws {
    let shown = try ShownTerminal(rows: 60, columns: 200)
    shown.drawNow()
    let fittedWidth = shown.cell.width
    let gestures = try #require(shown.scrollView.gestureRecognizers)
    let pinch = try #require(
      gestures.lazy.compactMap { $0 as? UIPinchGestureRecognizer }.first {
        $0 !== shown.scrollView.pinchGestureRecognizer
      })
    for _ in 0..<2 {
      pinch.state = .began
      pinch.scale = 1.5
      pinch.state = .changed
      #expect(await shown.becomes { pinch.scale == 1 })
      pinch.state = .ended
      #expect(await shown.becomes { pinch.state == .possible })
    }
    #expect(abs(shown.cell.width - fittedWidth * 2.25) < 0.01, "\(shown.cell.width / fittedWidth)")

    let doubleTap = try #require(gestures.lazy.compactMap { $0 as? UITapGestureRecognizer }.first)
    #expect(doubleTap.numberOfTapsRequired == 2)
    doubleTap.state = .ended
    #expect(await shown.becomes { shown.cell.width == fittedWidth })
  }

  @Test @MainActor
  func zoomingKeepsFollowingTheNewestOutputAndKeepsTheReadersRowOtherwise() throws {
    let shown = try ShownTerminal(rows: 60, columns: 200)
    shown.screen.apply(.output(Data((0..<300).map { "line \($0)\r\n" }.joined().utf8)))
    shown.drawNow()
    shown.scrollView.zoom(by: 3, at: CGPoint(x: 10, y: 100))
    shown.drawNow()
    shown.screen.apply(.output(Data("newest".utf8)))
    shown.drawNow()
    #expect(shown.label.hasSuffix("newest"))

    shown.scrollView.contentOffset.y = 100 * shown.cell.height
    shown.drawNow()
    #expect(shown.label.hasPrefix("line 100\n"))
    let point = CGPoint(x: 10, y: 10.5 * shown.cell.height)
    shown.scrollView.zoom(by: 0.5, at: point)
    shown.drawNow()
    let row = (shown.scrollView.contentOffset.y + point.y) / shown.cell.height
    #expect(abs(row - 110.5) < 0.2, "the row under the fingers moved to \(row)")
  }

  @Test @MainActor
  func drawingWhilePinchingTakesLessThanHalfACore() throws {
    let shown = try ShownTerminal(rows: 60, columns: 200)
    let words = (0..<60).map { row in
      "\u{1B}[\(row + 1);1H" + (0..<25).map { "\u{1B}[38;5;\((row + $0) % 256)mwords\($0 % 10)\u{1B}[0m " }.joined()
    }
    shown.screen.apply(.output(Data(words.joined().utf8)))
    shown.drawNow()
    let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    for _ in 0..<30 {
      shown.scrollView.zoom(by: 1.04, at: CGPoint(x: 200, y: 300))
      shown.drawNow()
    }
    let used = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1e9 / 30
    #expect(used * 30 < 0.5, "a step of a pinch takes \(used * 1000) ms")
  }
}
