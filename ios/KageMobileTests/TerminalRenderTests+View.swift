import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension TerminalRenderTests {
  @Test
  func aCellIsAsWideAsTheSessionNeedsToFit() {
    let narrow = TerminalLayout.fitting(columns: 200, width: 390, displayScale: 3, largestFontSize: 17)
    #expect(abs(narrow.cell.width * 200 - 390) < 0.01)
    let pixels = narrow.cell.height * 3
    #expect(pixels == pixels.rounded() && narrow.cell.height > narrow.cell.width)
    let roomy = TerminalLayout.fitting(columns: 40, width: 1000, displayScale: 2, largestFontSize: 17)
    #expect(roomy.fontSize == 17)
    #expect(roomy.cell.width * 40 < 1000)
    let half = TerminalLayout.fitting(columns: 100, width: 390, displayScale: 3, largestFontSize: 17)
    #expect(abs(half.fontSize / narrow.fontSize - 2) < 0.01)
  }

  @Test @MainActor
  func theLastColumnIsVisibleAndTheSessionKeepsItsSize() async throws {
    let shown = try ShownTerminal(rows: 60, columns: 200)
    shown.screen.apply(.output(Data("\u{1B}[1;200H\u{1B}[48;2;250;10;20m \u{1B}[0m\u{1B}[?25l".utf8)))
    #expect(await shown.showsColour(250, 10, 20, row: 0, column: 199))
    #expect(shown.scrollView.contentSize.width <= shown.scrollView.bounds.width)
    #expect(shown.screen.picture().columns == 200)
    #expect(shown.screen.picture().sessionRows == 60)
  }

  @Test @MainActor
  func outputAppearsAndOldTextGoes() async throws {
    let shown = try ShownTerminal(rows: 24, columns: 80)
    shown.screen.apply(
      .output(
        Data("\u{1B}[3;3H\u{1B}[48;2;10;200;30m  \u{1B}[41m\u{1B}[7;1H\u{1B}[38;5;2;7m  \u{1B}[0m\u{1B}[?25l".utf8)))
    #expect(await shown.showsColour(10, 200, 30, row: 2, column: 2))
    let green = shown.screen.picture().palette[2]
    #expect(await shown.showsColour(green.red, green.green, green.blue, row: 6, column: 0))
    shown.screen.apply(.output(Data("\u{1B}[3;3H\u{1B}[K".utf8)))
    #expect(await shown.becomes { shown.isStandardBackground(row: 2, column: 2) })
    #expect(shown.isColour(green.red, green.green, green.blue, row: 6, column: 0))
    shown.screen.clear()
    #expect(await shown.becomes { shown.isStandardBackground(row: 6, column: 0) })
  }

  @Test(arguments: ["M", "\u{2588}", "\u{4F60}", "\u{1F600}", "e\u{301}", "\u{1B}[1mM", "\u{1B}[3mo", "\u{1B}[2mM"])
  @MainActor
  func textIsDrawnInItsOwnCells(_ text: String) async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.screen.apply(.output(Data("\u{1B}[4;11H\(text)\u{1B}[0m\u{1B}[?25l".utf8)))
    #expect(await shown.becomes { shown.hasInk(row: 3, column: 10) })
    let isWide = shown.screen.picture().lines[3].cells[10].width == .wide
    #expect(shown.hasInk(row: 3, column: 11) == isWide)
    #expect(!shown.hasInk(row: 3, column: 8))
    #expect(!shown.hasInk(row: 3, column: 13))
    #expect(!shown.hasInk(row: 1, column: 10))
    #expect(!shown.hasInk(row: 5, column: 10))
  }

  @Test(arguments: [
    ("38;2;250;0;250;48;2;10;200;30", [10, 200, 30], [250, 0, 250]),
    ("7;38;2;250;0;250;48;2;10;200;30", [250, 0, 250], [10, 200, 30]),
    ("7", [0, 0, 0], [255, 255, 255]),
  ])
  @MainActor
  func textOnAColouredOrInverseCellIsDrawnInItsInk(_ style: String, paper: [Int], ink: [Int]) async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.window.overrideUserInterfaceStyle = .light
    func has(_ colour: [Int], column: Int) -> Bool {
      shown.pixels(row: 3, column: column).contains { zip($0, colour).allSatisfy { abs(Int($0) - $1) <= 8 } }
    }
    shown.screen.apply(.output(Data("\u{1B}[?25l\u{1B}[4;11H\u{1B}[\(style)mM\u{4F60} \u{1B}[0m".utf8)))
    #expect(await shown.becomes { has(paper, column: 13) })
    #expect(!has(ink, column: 13), "the blank cell beside the text has ink")
    #expect(has(paper, column: 10) && has(ink, column: 10))
    #expect(has(paper, column: 11) && has(ink, column: 11))
  }

  @Test(arguments: ["\u{2500}", "\u{2501}", "\u{2550}", "\u{2504}"]) @MainActor
  func aHorizontalBoxLineRunsThroughTheMiddleOfItsCells(_ line: String) async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.screen.apply(.output(Data("\u{1B}[?25l\u{1B}[4;11H\(line)\(line)\(line)".utf8)))
    #expect(await shown.becomes { (10..<13).allSatisfy { shown.hasInk(row: 3, column: $0) } })
    #expect(!shown.hasInk(row: 3, column: 8) && !shown.hasInk(row: 3, column: 14))
    for column in 10..<13 {
      let rows = shown.inkedRows(row: 3, column: column)
      #expect(rows.allSatisfy { (0.25...0.75).contains($0) }, "\(rows)")
    }
  }

  @Test(arguments: ["\u{2502}", "\u{2503}", "\u{2551}"]) @MainActor
  func aVerticalBoxLineFillsTheHeightOfItsCells(_ line: String) async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.screen.apply(.output(Data("\u{1B}[?25l\u{1B}[4;11H\(line)\u{1B}[5;11H\(line)".utf8)))
    #expect(await shown.becomes { (3..<5).allSatisfy { shown.hasInk(row: $0, column: 10) } })
    #expect(!shown.hasInk(row: 3, column: 9) && !shown.hasInk(row: 3, column: 11) && !shown.hasInk(row: 6, column: 10))
    for row in 3..<5 {
      let rows = shown.inkedRows(row: row, column: 10)
      #expect(rows.count >= 2 && (rows.last ?? 0) - (rows.first ?? 1) > 0.8, "\(rows)")
    }
  }

  @Test(arguments: ["\u{256D}", "\u{256E}", "\u{2570}", "\u{256F}", "\u{250C}", "\u{2518}", "\u{253C}", "\u{23BF}"])
  @MainActor
  func cornersAndCrossingsOfABoxAreDrawnInTheirCell(_ corner: String) async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.screen.apply(.output(Data("\u{1B}[?25l\u{1B}[4;11H\(corner)".utf8)))
    #expect(await shown.becomes { shown.hasInk(row: 3, column: 10) })
    #expect(!shown.hasInk(row: 3, column: 8) && !shown.hasInk(row: 3, column: 12))
  }

  @Test @MainActor
  func aSymbolInOneCellIsDrawnAsTextNotAsAnEmoji() async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.screen.apply(.output(Data("\u{1B}[?25l\u{1B}[4;11H\u{1B}[38;2;0;200;0m\u{23FA}\u{1B}[0m".utf8)))
    #expect(await shown.becomes { shown.hasInk(row: 3, column: 10) })
    #expect(shown.pixels(row: 3, column: 10).allSatisfy { $0[1] >= 195 && abs(Int($0[0]) - Int($0[2])) <= 2 })
  }

  @Test(arguments: ["4", "4:2", "4:3", "4:4", "4:5", "9"]) @MainActor
  func linesUnderAndThroughTextAreDrawn(_ code: String) async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.screen.apply(.output(Data("\u{1B}[?25l\u{1B}[4;11H\u{1B}[\(code)m   \u{1B}[0m".utf8)))
    #expect(await shown.becomes { (10..<13).allSatisfy { shown.hasInk(row: 3, column: $0) } })
    #expect(!shown.hasInk(row: 3, column: 14))
  }

  @Test @MainActor
  func theCursorIsDrawn() async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.screen.apply(.output(Data("\u{1B}[4;11H".utf8)))
    #expect(await shown.becomes { shown.hasInk(row: 3, column: 10) })
    shown.screen.apply(.output(Data("\u{1B}[6;11H".utf8)))
    #expect(await shown.becomes { shown.hasInk(row: 5, column: 10) })
    #expect(!shown.hasInk(row: 3, column: 10))
  }

  @Test @MainActor
  func defaultColoursFollowLightAndDark() async throws {
    let shown = try ShownTerminal(rows: 10, columns: 30)
    shown.screen.apply(.output(Data("\u{1B}[?25l\u{1B}[7m \u{1B}[0m".utf8)))
    for style in [UIUserInterfaceStyle.light, .dark, .light] {
      shown.window.overrideUserInterfaceStyle = style
      let paper: UInt8 = style == .dark ? 0 : 255
      #expect(await shown.showsColour(paper, paper, paper, row: 2, column: 2))
      #expect(await shown.showsColour(255 - paper, 255 - paper, 255 - paper, row: 0, column: 0))
    }
  }

  @Test @MainActor
  func historyStaysInPlaceWhileReadingAndTheNewestRowsFollowOtherwise() async throws {
    let shown = try ShownTerminal(rows: 24, columns: 80)
    let history = (0..<200).map { "line \($0)\r\n" }.joined()
    shown.screen.apply(.output(Data(history.utf8)))
    #expect(await shown.becomes { shown.label.contains("line 199") })
    #expect(!shown.label.contains("line 10\n"))
    shown.scrollView.setContentOffset(.zero, animated: false)
    shown.drawNow()
    #expect(shown.label.hasPrefix("line 0\n"))
    #expect(await shown.becomes { shown.label.hasPrefix("line 0\n") })
    shown.screen.apply(.output(Data("while reading\r\n".utf8)))
    #expect(await shown.becomes { shown.scrollView.contentSize.height >= 202 * shown.cell.height - 1 })
    #expect(shown.label.hasPrefix("line 0\n"))
    let bottom = shown.scrollView.contentSize.height - shown.scrollView.bounds.height
    shown.scrollView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
    #expect(await shown.becomes { shown.label.contains("while reading") })
    shown.screen.apply(.output(Data("newest\r\n".utf8)))
    #expect(await shown.becomes { shown.label.contains("newest") })
    shown.window.frame.size.height = 400
    shown.window.layoutIfNeeded()
    shown.drawNow()
    #expect(shown.label.hasSuffix("newest"))
  }

  @Test @MainActor
  func aFreshScreenKeepsTheReadersPlaceCountedFromTheNewestRow() throws {
    let shown = try ShownTerminal(rows: 24, columns: 80)
    func history(_ lines: Range<Int>) -> Data { Data(lines.map { "line \($0)\r\n" }.joined().utf8) }
    shown.screen.apply(.screen(DeviceWatchScreen(rows: 24, columns: 80, content: history(0..<400))))
    shown.drawNow()
    shown.scrollView.contentOffset.y -= 60 * shown.cell.height
    shown.drawNow()
    let reading = shown.label
    #expect(reading.contains("line 330\n"))
    shown.screen.apply(.screen(DeviceWatchScreen(rows: 24, columns: 80, content: history(200..<400))))
    shown.drawNow()
    #expect(shown.label == reading)
  }

  @Test @MainActor
  func theVisibleTextIsTheAccessibilityLabel() async throws {
    let shown = try ShownTerminal(rows: 4, columns: 30)
    #expect(shown.scrollView.canvas.isAccessibilityElement)
    #expect(shown.label == "Empty terminal")
    shown.screen.apply(.output(Data("\u{4F60} one\r\n\u{1B}[31mtwo".utf8)))
    #expect(await shown.becomes { shown.label == "\u{4F60} one\ntwo" })
  }

  @Test @MainActor
  func redrawingAWholeBusyScreenTakesLessThanHalfACoreAtThirtyChangesASecond() throws {
    let shown = try ShownTerminal(rows: 60, columns: 200)
    let changes = (0..<60).map { change in
      let rows = (0..<60).map { row in
        let words = (0..<25).map { "\u{1B}[38;5;\((change + row + $0) % 256)mword\(($0 + change) % 10)\u{1B}[0m  " }
        return "\u{1B}[\(row + 1);1H" + words.joined()
      }
      return Data(("\u{1B}[?2026h" + rows.joined() + "\u{1B}[?2026l").utf8)
    }
    shown.drawNow()
    let start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    for change in changes {
      shown.screen.apply(.output(change))
      shown.drawNow()
    }
    let used = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - start) / 1e9 / Double(changes.count)
    #expect(used * 30 < 0.5)
  }
}

@MainActor
final class ShownTerminal {
  let screen: TerminalScreen
  let window: UIWindow
  let scrollView: TerminalScrollView
  private let fittedCell: CGSize
  var cell: CGSize { scrollView.layout.cell.height > 0 ? scrollView.layout.cell : fittedCell }

  convenience init(rows: Int, columns: Int) throws {
    let screen = TerminalScreen()
    screen.apply(.screen(DeviceWatchScreen(rows: rows, columns: columns, content: Data())))
    try self.init(screen)
  }

  init(_ screen: TerminalScreen, size: CGSize = CGSize(width: 390, height: 700)) throws {
    self.screen = screen
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    window = UIWindow(windowScene: scene)
    window.frame = CGRect(origin: .zero, size: size)
    window.rootViewController = UIHostingController(rootView: TerminalScreenView(screen: screen).ignoresSafeArea())
    window.isHidden = false
    window.layoutIfNeeded()
    scrollView = try #require(window.first(TerminalScrollView.self))
    fittedCell =
      TerminalLayout.fitting(
        columns: screen.picture().columns, width: scrollView.bounds.width,
        displayScale: window.traitCollection.displayScale,
        largestFontSize: UIFont.preferredFont(forTextStyle: .body).pointSize
      ).cell
  }

  nonisolated deinit {}

  var label: String { scrollView.canvas.accessibilityLabel ?? "" }

  func drawNow() {
    scrollView.showNewest()
    CATransaction.flush()
  }

  func showsColour(_ red: UInt8, _ green: UInt8, _ blue: UInt8, row: Int, column: Int) async -> Bool {
    await becomes { self.isColour(red, green, blue, row: row, column: column) }
  }

  func isColour(_ red: UInt8, _ green: UInt8, _ blue: UInt8, row: Int, column: Int) -> Bool {
    let pixels = pixels(row: row, column: column)
    return !pixels.isEmpty
      && pixels.allSatisfy { pixel in zip(pixel, [red, green, blue]).allSatisfy { abs(Int($0) - Int($1)) <= 2 } }
  }

  func isStandardBackground(row: Int, column: Int) -> Bool {
    let isDark = window.traitCollection.userInterfaceStyle == .dark
    return isDark ? isColour(0, 0, 0, row: row, column: column) : isColour(255, 255, 255, row: row, column: column)
  }

  func hasInk(row: Int, column: Int) -> Bool {
    !pixels(row: row, column: column).isEmpty && !isStandardBackground(row: row, column: column)
  }

  func becomes(within seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    let display = DisplayFrames()
    defer { display.stop() }
    for await _ in display.frames {
      if condition() { return true }
      if ContinuousClock.now > deadline { return false }
    }
    return false
  }

  func pixels(row: Int, column: Int) -> [[UInt8]] {
    let cell = cell
    guard cell.width > 0, let image = image() else { return [] }
    let top = CGFloat(row) * cell.height - scrollView.contentOffset.y
    let left = CGFloat(column) * cell.width - scrollView.contentOffset.x
    let area = CGRect(x: left, y: top, width: cell.width, height: cell.height)
      .applying(CGAffineTransform(scaleX: window.traitCollection.displayScale, y: window.traitCollection.displayScale))
      .insetBy(dx: 1, dy: 1)
    return image.pixels(in: area)
  }

  func inkedRows(row: Int, column: Int) -> [Double] {
    let pixels = pixels(row: row, column: column)
    let width = Int(cell.width * window.traitCollection.displayScale) - 2
    let height = pixels.count / max(1, width)
    return (0..<height).filter { line in
      pixels[line * width..<(line + 1) * width].contains { $0.contains { $0 < 128 } }
    }.map { (Double($0) + 0.5) / Double(height) }
  }

  private func image() -> PixelImage? {
    let canvas = scrollView.canvas
    return PixelImage(size: canvas.bounds.size, scale: window.traitCollection.displayScale) { context in
      UIGraphicsPushContext(context)
      canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: true)
      UIGraphicsPopContext()
    }
  }
}

extension UIView {
  func first<Found: UIView>(_ kind: Found.Type) -> Found? {
    if let found = self as? Found { return found }
    for child in subviews { if let found = child.first(kind) { return found } }
    return nil
  }
}

struct PixelImage {
  private let width: Int
  private let height: Int
  private var bytes: [UInt8]

  init?(size: CGSize, scale: CGFloat, draw: (CGContext) -> Void) {
    width = Int(size.width * scale)
    height = Int(size.height * scale)
    guard width > 0, height > 0 else { return nil }
    let (width, height) = (width, height)
    bytes = [UInt8](repeating: 0, count: width * height * 4)
    let isDrawn = bytes.withUnsafeMutableBytes { buffer in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.translateBy(x: 0, y: CGFloat(height))
      context.scaleBy(x: scale, y: -scale)
      draw(context)
      return true
    }
    guard isDrawn else { return nil }
  }

  func pixels(in area: CGRect) -> [[UInt8]] {
    let rows = Int(area.minY.rounded(.up))..<Int(area.maxY.rounded(.down))
    let columns = Int(area.minX.rounded(.up))..<Int(area.maxX.rounded(.down))
    return rows.clamped(to: 0..<height).flatMap { row in
      columns.clamped(to: 0..<width).map { column in
        Array(bytes[(row * width + column) * 4..<(row * width + column) * 4 + 3])
      }
    }
  }
}

@MainActor
final class DisplayFrames: NSObject {
  let frames: AsyncStream<Void>
  private let shown: AsyncStream<Void>.Continuation
  private var link: CADisplayLink?

  override init() {
    (frames, shown) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    super.init()
    link = CADisplayLink(target: self, selector: #selector(tick))
    link?.add(to: .main, forMode: .common)
  }

  nonisolated deinit {}

  func stop() { link?.invalidate() }

  @objc private func tick() { shown.yield() }
}
