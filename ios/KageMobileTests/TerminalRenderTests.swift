import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

struct TerminalRenderTests {
  struct Size: CustomTestStringConvertible, Sendable {
    var columns: Int
    var rows: Int

    var testDescription: String { "\(columns)x\(rows)" }
  }

  static let sizes = [
    Size(columns: 80, rows: 24), Size(columns: 41, rows: 13), Size(columns: 132, rows: 43),
    Size(columns: 200, rows: 60),
  ]

  enum Detail: CaseIterable {
    case cursor
    case styles
    case laterOutput
  }

  static let notInACapture: [String: Set<Detail>] = [
    "tab stops": [.laterOutput],
    "origin mode": [.cursor, .laterOutput],
    "erased with a colour": [.styles],
    "soft reset": [.styles],
    "alternate screen": [.laterOutput],
    "older alternate screens": [.laterOutput],
  ]

  @Test(arguments: TerminalCase.all, sizes)
  func aSessionLooksAsZmxReportsIt(_ fixture: TerminalCase, size: Size) async throws {
    let reported = try await ZmxBench().screens(
      .init(columns: size.columns, rows: size.rows, write: fixture.pieces))
    try #require(reported.count == fixture.writes.count)
    for (index, zmx) in reported.enumerated() {
      let picture = Self.picture(size, output: Array(fixture.pieces.prefix(index + 1)))
      #expect(picture.lines.map(\.text) == zmx.lines(rows: size.rows), "after write \(index)")
      #expect(picture.lines.allSatisfy { $0.cells.count == size.columns })
    }
  }

  @Test(arguments: TerminalCase.all, [sizes[0], sizes[3]])
  func aViewerThatJoinsLaterSeesTheSameScreen(_ fixture: TerminalCase, size: Size) async throws {
    let reported = try await ZmxBench().screens(
      .init(columns: size.columns, rows: size.rows, write: fixture.pieces))
    try #require(reported.count == fixture.writes.count)
    let compared = Set(Detail.allCases).subtracting(Self.notInACapture[fixture.name] ?? [])
    for (index, zmx) in reported.enumerated() {
      let joined = Self.picture(size, content: zmx.screen)
      let live = Self.picture(size, output: Array(fixture.pieces.prefix(index + 1)))
      #expect(joined.lines.map(\.text) == zmx.lines(rows: size.rows), "joined after write \(index)")
      if compared.contains(.cursor) {
        #expect(Self.cursorPlace(joined) == Self.cursorPlace(live), "cursor after write \(index)")
      }
      if compared.contains(.styles) {
        #expect(Self.looks(joined) == Self.looks(live), "styles after write \(index)")
      }
      guard compared.contains(.laterOutput) else { continue }
      let followed = Self.picture(size, content: zmx.screen, output: Array(fixture.pieces.dropFirst(index + 1)))
      #expect(
        followed.lines.map(\.text) == reported.last?.lines(rows: size.rows), "joined after write \(index), at the end")
    }
  }

  @Test(arguments: TerminalCase.all)
  func outputSplitAnywhereLooksTheSame(_ fixture: TerminalCase) async throws {
    let size = Self.sizes[0]
    let output = fixture.pieces.reduce(Data(), +)
    let zmx = try #require(await ZmxBench().screens(.init(write: [output])).last)
    let whole = Self.picture(size, output: [output])
    #expect(whole.lines.map(\.text) == zmx.lines(rows: size.rows))
    for cut in 1..<max(2, output.count) {
      let split = Self.picture(size, output: [Data(output.prefix(cut)), Data(output.dropFirst(cut))])
      guard split.lines == whole.lines, split.cursor == whole.cursor else {
        Issue.record("split after byte \(cut): \(split.lines.map(\.text))")
        return
      }
    }
    let bytes = Self.picture(size, output: output.map { Data([$0]) })
    #expect(bytes.lines == whole.lines)
    #expect(bytes.cursor == whole.cursor)
  }

  @Test
  func aProgramThatWritesSlowlyIsFollowedFromWhereTheViewerJoined() async throws {
    let bench = try ZmxBench()
    var ask = ZmxBench.Ask(write: (0..<40).map { Data("row \($0)\r\n".utf8) }, pause: 0.01, close: false)
    let opened = try await bench.screens(ask)
    #expect(opened.map(\.text) == [""])
    ask.write = []
    ask.pause = nil
    ask.close = true
    let zmx = try #require(await bench.screens(ask).last)
    #expect(zmx.text.contains("row 39"))
    #expect(Self.picture(Self.sizes[0], content: zmx.screen).lines.map(\.text) == zmx.lines(rows: 24))
  }

  @Test
  func cellsCarryTheSessionsColoursAndStyles() {
    let picture = Self.picture(
      Size(columns: 20, rows: 4),
      output: [
        Data("p\u{1B}[31mr\u{1B}[92mb\u{1B}[38;5;200mx\u{1B}[0;48;2;1;2;3mt\u{1B}[0;41;97mw\r\n".utf8),
        Data("\u{1B}[0;1mb\u{1B}[0;2md\u{1B}[0;3mi\u{1B}[0;7mv\u{1B}[0;8mh\u{1B}[0;9ms\u{1B}[0;1;3;9ma\r\n".utf8),
        Data("\u{1B}[0;4mu\u{1B}[4:2md\u{1B}[4:3mc\u{1B}[4:4mo\u{1B}[4:5;58;5;9ma\u{1B}[0mn\r\n".utf8),
        Data("\u{4F60}e\u{301}\u{1B}[42m\u{1B}[K\u{1B}[0m".utf8),
      ])
    let styles = picture.lines.map { $0.cells.map(\.style) }
    let rgb = TerminalColor.rgb(TerminalRGB(red: 1, green: 2, blue: 3))
    #expect(
      Array(styles[0].prefix(7)) == [
        TerminalStyle(), TerminalStyle(foreground: .palette(1)), TerminalStyle(foreground: .palette(10)),
        TerminalStyle(foreground: .palette(200)), TerminalStyle(background: rgb),
        TerminalStyle(foreground: .palette(15), background: .palette(1)), TerminalStyle(),
      ])
    #expect(
      styles[1].prefix(7).map(\.traits) == [
        .bold, .dim, .italic, .inverse, .invisible, .strikethrough, [.bold, .italic, .strikethrough],
      ])
    #expect(styles[2].prefix(6).map(\.underline) == [.single, .double, .curly, .dotted, .dashed, .none])
    #expect(
      styles[2].prefix(6).map(\.underlineColor) == [.standard, .standard, .standard, .standard, .palette(9), .standard])
    let last = picture.lines[3].cells
    #expect(last.prefix(4).map(\.text) == ["\u{4F60}", "", "e\u{301}", ""])
    #expect(last.prefix(4).map(\.width) == [.wide, .coveredByWide, .narrow, .narrow])
    #expect(last[3...].allSatisfy { $0.style == TerminalStyle(background: .palette(2)) })
    #expect(picture.cursor == TerminalCursor(row: 3, column: 3, shape: .block))
    #expect(picture.palette.count == 256)
  }

  @Test
  func aPaletteColourTheSessionChangesShowsEverywhere() {
    let screen = TerminalScreen()
    screen.apply(.screen(DeviceWatchScreen(rows: 4, columns: 20, content: Data("\u{1B}[31mred".utf8))))
    let before = screen.picture()
    screen.apply(.output(Data("\u{1B}]4;1;#010203\u{7}".utf8)))
    let after = screen.picture()
    #expect(after.palette[1] == TerminalRGB(red: 1, green: 2, blue: 3))
    #expect(after.linesChanged(since: before) == IndexSet(0..<4))
  }

  @Test
  func theCursorIsShownUnlessTheProgramHidesIt() {
    let size = Size(columns: 20, rows: 4)
    #expect(Self.picture(size, output: [Data("\u{1B}[2;5H".utf8)]).cursor == .init(row: 1, column: 4, shape: .block))
    #expect(Self.picture(size, output: [Data("\u{1B}[6 q".utf8)]).cursor == .init(row: 0, column: 0, shape: .bar))
    #expect(Self.picture(size, output: [Data("\u{1B}[3 q".utf8)]).cursor == .init(row: 0, column: 0, shape: .underline))
    #expect(Self.picture(size, output: [Data("\u{1B}[?25l".utf8)]).cursor == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func aFrameThatNeverEndsIsShownAfterASecond() async throws {
    let clock = ManualClock()
    let screen = TerminalScreen(clock: clock)
    screen.apply(.screen(DeviceWatchScreen(rows: 4, columns: 20, content: Data("before".utf8))))
    screen.apply(.output(Data("\r\nsecond\u{1B}[?2026h\u{1B}[2J\u{1B}[Hhalf".utf8)))
    #expect(Self.text(screen) == ["before", "second", "", ""])
    try #require(await clock.hasSleeper())
    #expect(clock.advance(by: .milliseconds(900)) == 0)
    screen.apply(.output(Data(" a frame".utf8)))
    #expect(Self.text(screen) == ["before", "second", "", ""])
    let changes = screen.changes()
    #expect(clock.advance(by: .milliseconds(200)) == 1)
    _ = await changes.first { _ in Self.text(screen)[0] != "before" }
    #expect(Self.text(screen) == ["half a frame", "", "", ""])
    screen.apply(.output(Data("\r\nmore".utf8)))
    #expect(Self.text(screen)[1] == "more")
    screen.apply(.output(Data("\u{1B}[?2026l\u{1B}[?2026h\u{1B}[2Jnext".utf8)))
    #expect(Self.text(screen)[1] == "more")
    screen.apply(.output(Data("\u{1B}[?2026l".utf8)))
    #expect(Self.text(screen)[1] == "    next")
  }

  @Test(.timeLimit(.minutes(1)))
  func framesThatFollowEachOtherAreEachShownWhole() async throws {
    let clock = ManualClock()
    let screen = TerminalScreen(clock: clock)
    screen.apply(.screen(DeviceWatchScreen(rows: 2, columns: 20, content: Data())))
    screen.apply(.output(Data("\u{1B}[?2026h\u{1B}[Hone".utf8)))
    try #require(await clock.hasSleeper())
    clock.advance(by: .milliseconds(900))
    screen.apply(.output(Data(" done\u{1B}[?2026l\u{1B}[?2026h\u{1B}[Htwo".utf8)))
    try #require(await clock.hasSleeper())
    #expect(clock.advance(by: .milliseconds(200)) == 0, "the first frame ended, so nothing waits for it any more")
    #expect(Self.text(screen) == ["one done", ""])
  }

  @Test
  func aScreenSentInTheMiddleOfAFrameIsShownAtOnce() {
    let screen = TerminalScreen(clock: ManualClock())
    screen.apply(.screen(DeviceWatchScreen(rows: 2, columns: 20, content: Data("\u{1B}[?2026hjoined".utf8))))
    #expect(Self.text(screen) == ["joined", ""])
    screen.apply(.output(Data("\u{1B}[H\u{1B}[Jne".utf8)))
    #expect(Self.text(screen) == ["joined", ""])
    screen.apply(.output(Data("xt\u{1B}[?2026l".utf8)))
    #expect(Self.text(screen) == ["next", ""])
  }

  @Test
  func aNewScreenReplacesTheOldOneAndItsSize() {
    let screen = TerminalScreen(clock: ManualClock())
    screen.apply(.output(Data("too early".utf8)))
    #expect(screen.picture() == .empty)
    screen.apply(.screen(DeviceWatchScreen(rows: 3, columns: 10, content: Data("old\r\n\u{1B}[31m\u{1B}[?2026h".utf8))))
    let old = screen.picture()
    screen.apply(.screen(DeviceWatchScreen(rows: 5, columns: 30, content: Data("new".utf8))))
    let new = screen.picture()
    #expect(new.lines.map(\.text) == ["new", "", "", "", ""])
    #expect(new.lines.map(\.cells.count) == [30, 30, 30, 30, 30])
    #expect(new.lines[0].cells[0].style == TerminalStyle())
    #expect(new.linesChanged(since: old) == IndexSet(0..<5))
    screen.apply(.output(Data(" output".utf8)))
    #expect(Self.text(screen)[0] == "new output")
    screen.apply(.ended)
    #expect(Self.text(screen)[0] == "new output")
    screen.clear()
    #expect(screen.picture() == .empty)
    screen.apply(.screen(DeviceWatchScreen(rows: 0, columns: 0, content: Data())))
    #expect(screen.picture().lines.map(\.cells.count) == Array(repeating: 80, count: 24))
  }

  @Test
  func queriesAreNeverAnswered() throws {
    let kit = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "KageMobileKit")
    let files = try #require(FileManager.default.enumerator(at: kit, includingPropertiesForKeys: nil))
    let sources = try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
      .map { try String(contentsOf: $0, encoding: .utf8) }.joined()
    let installed = Set(sources.matches(of: /GHOSTTY_TERMINAL_OPT_[A-Z_]+/).map { String($0.output) })
    #expect(
      installed == [
        "GHOSTTY_TERMINAL_OPT_USERDATA", "GHOSTTY_TERMINAL_OPT_RENDER_HOLD", "GHOSTTY_TERMINAL_OPT_MODE",
        "GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES",
      ],
      "the terminal answers the session only through a callback set as an option")
  }

  @Test
  func onlyTheLinesThatChangedAreDrawnAgain() {
    let screen = TerminalScreen(clock: ManualClock())
    screen.apply(.screen(DeviceWatchScreen(rows: 5, columns: 20, content: Data("a\r\nb\r\nc\u{1B}[H".utf8))))
    let first = screen.picture()
    #expect(first.linesChanged(since: .empty) == IndexSet(0..<5))
    #expect(screen.picture().linesChanged(since: first).isEmpty)
    screen.apply(.output(Data("\u{1B}[4;1Hd".utf8)))
    let second = screen.picture()
    #expect(second.linesChanged(since: first).contains(3))
    #expect(!second.linesChanged(since: first).contains(1))
    screen.apply(.output(Data("\u{1B}[2;1H".utf8)))
    var earlier = screen.picture()
    #expect(earlier.linesChanged(since: second).isSuperset(of: [1, 3]))
    for changeOfCursor in ["\u{1B}[4 q", "\u{1B}[?25l", "\u{1B}[?25h"] {
      screen.apply(.output(Data(changeOfCursor.utf8)))
      let picture = screen.picture()
      #expect(picture.linesChanged(since: earlier) == [1])
      earlier = picture
    }
  }

  @Test(arguments: TerminalCase.all)
  func drawingOnlyTheChangedLinesGivesTheWholeScreen(_ fixture: TerminalCase) {
    let window = TerminalWindow(height: 40)
    let screen = TerminalScreen(clock: ManualClock())
    screen.apply(.screen(DeviceWatchScreen(rows: 24, columns: 80, content: Data())))
    var shown = TerminalPicture.empty
    var drawn: [TerminalLine] = []
    for piece in fixture.pieces {
      screen.apply(.output(piece))
      let picture = screen.picture(window)
      if drawn.count != picture.lines.count {
        drawn = Array(repeating: TerminalLine(cells: []), count: picture.lines.count)
      }
      for line in picture.linesChanged(since: shown) { drawn[line] = picture.lines[line] }
      shown = picture
    }
    screen.apply(.ended)
    let last = screen.picture(window)
    for line in last.linesChanged(since: shown) { drawn[line] = last.lines[line] }
    let fresh = Self.picture(Self.sizes[0], output: fixture.pieces, window: window)
    #expect(drawn == fresh.lines)
  }

  @Test
  func historyShowsAboveTheSessionAndStaysPutWhileOutputArrives() {
    let screen = TerminalScreen(clock: ManualClock())
    let content = Data((0..<30).map { "line \($0)\r\n" }.joined().utf8)
    screen.apply(.screen(DeviceWatchScreen(rows: 5, columns: 20, content: content)))
    let newest = screen.picture(TerminalWindow(height: 8))
    #expect(newest.totalRows == 31)
    #expect(newest.firstRow + newest.lines.count == 31)
    #expect(newest.text(ofRows: 23..<31) == "line 23\nline 24\nline 25\nline 26\nline 27\nline 28\nline 29\n")
    #expect(newest.cursor?.row == 30)
    let above = TerminalWindow(height: 8, top: 10)
    #expect(screen.picture(above).text(ofRows: 10..<18).hasPrefix("line 10\nline 11\n"))
    #expect(screen.picture(above).text(ofRows: 10..<18).hasSuffix("line 17"))
    screen.apply(.output(Data("more\r\nand more\r\n".utf8)))
    #expect(screen.picture(above).text(ofRows: 10..<18).hasPrefix("line 10\n"))
    #expect(screen.picture(above).totalRows == 33)
    #expect(screen.picture(TerminalWindow(height: 8)).text(ofRows: 25..<33).hasSuffix("line 29\nmore\nand more\n"))
    #expect(screen.picture(TerminalWindow(height: 8, top: 0)).text(ofRows: 0..<2) == "line 0\nline 1")
    #expect(screen.picture(TerminalWindow(height: 3)).text(ofRows: 30..<33) == "more\nand more\n")
  }

  @Test
  func aBurstOfOutputIsAnnouncedOnce() async {
    var screen: TerminalScreen? = TerminalScreen(clock: ManualClock())
    var announced = screen?.changes().makeAsyncIterator()
    screen?.apply(.screen(DeviceWatchScreen(rows: 2, columns: 20, content: Data())))
    for index in 0..<100 { screen?.apply(.output(Data("\r\(index)".utf8))) }
    #expect(await announced?.next() != nil)
    #expect(screen?.picture().lines.first?.text == "99")
    screen?.apply(.output(Data("\rlast".utf8)))
    screen = nil
    #expect(await announced?.next() != nil)
    #expect(await announced?.next() == nil)
  }

  @Test
  func eachMacHasItsOwnScreen() {
    let screens = TerminalScreens()
    let client = TerminalScreensClient.live(screens)
    let (first, second) = (UUID(), UUID())
    client.apply(first, .screen(DeviceWatchScreen(rows: 2, columns: 20, content: Data("first".utf8))))
    client.apply(second, .screen(DeviceWatchScreen(rows: 2, columns: 20, content: Data("second".utf8))))
    client.apply(first, .output(Data(" mac".utf8)))
    #expect(Self.text(screens.screen(for: first)) == ["first mac", ""])
    #expect(Self.text(screens.screen(for: second)) == ["second", ""])
    let watched = screens.screen(for: first)
    client.clear(first)
    #expect(watched.picture() == .empty)
    #expect(Self.text(screens.screen(for: second)) == ["second", ""])
  }

  static func picture(
    _ size: Size, content: Data = Data(), output: [Data] = [], window: TerminalWindow = .sessionRows
  ) -> TerminalPicture {
    let screen = TerminalScreen(clock: ManualClock())
    screen.apply(.screen(DeviceWatchScreen(rows: size.rows, columns: size.columns, content: content)))
    for piece in output { screen.apply(.output(piece)) }
    screen.apply(.ended)
    return screen.picture(window)
  }

  private static func text(_ screen: TerminalScreen) -> [String] { screen.picture().lines.map(\.text) }

  private static func cursorPlace(_ picture: TerminalPicture) -> [Int]? {
    picture.cursor.map { [$0.row - (picture.totalRows - picture.sessionRows), $0.column] }
  }

  private static func looks(_ picture: TerminalPicture) -> [[TerminalCell]] {
    let last = picture.lines.suffix(picture.sessionRows)
    return last.map { line in
      line.cells.map { cell in
        var cell = cell
        if cell.text == " " { cell.text = "" }
        guard cell.text.isEmpty else { return cell }
        let isDrawn = cell.style.underline != .none || !cell.style.traits.isDisjoint(with: [.inverse, .strikethrough])
        if !isDrawn { cell.style = TerminalStyle(background: cell.style.background) }
        return cell
      }
    }
  }
}
