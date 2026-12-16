import AppKit
import Clocks
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct FileExplorerKeyboardTests {
  @Test func downAndUpWalkTheRowsShown() async throws {
    let bench = await FilePreviewBench.loaded()
    #expect(bench.rows == ["sub", ".env", "a.txt", "b.txt"])
    var walked: [String?] = []
    for _ in 0..<5 {
      #expect(bench.browser.press(.down))
      walked.append(bench.selected)
    }
    #expect(walked == ["sub", ".env", "a.txt", "b.txt", "b.txt"])
    walked = []
    for _ in 0..<4 {
      #expect(bench.browser.press(.up))
      walked.append(bench.selected)
    }
    #expect(walked == ["a.txt", ".env", "sub", "sub"])
  }

  @Test func upWithNothingSelectedStartsAtTheLastRow() async {
    let bench = await FilePreviewBench.loaded()
    #expect(bench.browser.press(.up))
    #expect(bench.selected == "b.txt")
  }

  @Test func aWalkGoesThroughAnOpenFolder() async throws {
    let bench = await FilePreviewBench.loaded()
    try await bench.expand("sub")
    #expect(bench.rows == ["sub", "deeper", "inner.txt", ".env", "a.txt", "b.txt"])
    for _ in 0..<3 { _ = bench.browser.press(.down) }
    #expect(bench.selected == "inner.txt")
  }

  @Test func rightOpensAFolderThenGoesToItsFirstEntry() async throws {
    let bench = await FilePreviewBench.loaded()
    bench.model.select(try bench.node("sub"))

    #expect(bench.browser.press(.right))
    #expect(bench.selected == "sub")
    #expect(await serveEventually(timeout: .seconds(20)) { @MainActor in bench.rows.contains("deeper") })

    #expect(bench.browser.press(.right))
    #expect(bench.selected == "deeper")
  }

  @Test func rightWhileTheFolderIsStillListedDoesNotCloseIt() async throws {
    let bench = await FilePreviewBench.loaded()
    let sub = try bench.node("sub")
    bench.model.select(sub)

    _ = bench.browser.press(.right)
    _ = bench.browser.press(.right)

    #expect(await serveEventually(timeout: .seconds(20)) { @MainActor in bench.rows.contains("deeper") })
    await HostedView.nextRunLoopTurn()
    #expect(bench.model.isExpanded(sub.url))
  }

  @Test func leftClosesAnOpenFolderElseGoesToTheParent() async throws {
    let bench = await FilePreviewBench.loaded()
    try await bench.expand("sub")
    bench.model.select(try bench.node("inner.txt"))

    #expect(bench.browser.press(.left))
    #expect(bench.selected == "sub")

    #expect(bench.browser.press(.left))
    #expect(
      await serveEventually(timeout: .seconds(20)) { @MainActor in
        bench.rows == ["sub", ".env", "a.txt", "b.txt"]
      })
    #expect(bench.selected == "sub")

    #expect(bench.browser.press(.left))
    #expect(bench.selected == "sub")
  }

  @Test func leftFromAClosedFolderGoesToItsParent() async throws {
    let bench = await FilePreviewBench.loaded()
    try await bench.expand("sub")
    bench.model.select(try bench.node("deeper"))
    _ = bench.browser.press(.left)
    #expect(bench.selected == "sub")
  }

  @Test func returnOnAFolderOpensAndClosesIt() async throws {
    let bench = await FilePreviewBench.loaded()
    let sub = try bench.node("sub")
    bench.model.select(sub)

    #expect(bench.browser.press(.returnKey))
    #expect(await serveEventually(timeout: .seconds(20)) { @MainActor in bench.rows.contains("deeper") })
    #expect(bench.browser.press(.returnKey))
    #expect(await serveEventually(timeout: .seconds(20)) { @MainActor in !bench.model.isExpanded(sub.url) })
    #expect(bench.openedInTabs.isEmpty)
  }

  @Test func aFileReachedWithAKeyIsReadOnceTheSelectionRested() async throws {
    let source = FilePreviewBench.tree()
    let bench = await FilePreviewBench.loaded(source)
    bench.model.select(try bench.node(".env"))

    _ = bench.browser.press(.down)
    #expect(bench.selected == "a.txt")
    await bench.clock.advance(by: .milliseconds(149))
    #expect(bench.shown == nil)
    #expect(source.readPaths.isEmpty)

    await bench.clock.advance(by: .milliseconds(1))
    await bench.restEnded()
    #expect(bench.shown == "a.txt")
    #expect(await bench.settled())
    #expect(bench.preview.viewer.text == "a")
  }

  @Test func theSelectionRestsFor150Milliseconds() async throws {
    let clock = DeadlineClock()
    let preview = FilePreview(source: FilePreviewBench.tree(), clock: clock) { _ in false }

    preview.reach(URL(filePath: "/repo/a.txt"))

    #expect(await serveEventually(timeout: .seconds(20)) { !clock.deadlines.value.isEmpty })
    #expect(clock.deadlines.value == [.milliseconds(150)])
  }

  @Test func holdingAKeyDownReadsNothingOnTheWay() async throws {
    let source = InMemoryFileSystemSource()
    for number in 10..<60 { source.addFile("/repo/file\(number).txt", "\(number)") }
    let bench = await FilePreviewBench.loaded(source)

    for _ in 0..<50 {
      _ = bench.browser.press(.down)
      await bench.clock.advance(by: .milliseconds(30))
    }
    #expect(source.readPaths.isEmpty)
    await bench.rest()
    #expect(await bench.settled())
    #expect(source.readPaths == ["/repo/file59.txt"])
  }

  @Test func reachingAFolderLeavesThePreviewAsItIs() async throws {
    let source = FilePreviewBench.tree()
    let bench = await FilePreviewBench.loaded(source)
    try bench.click("a.txt")
    #expect(await bench.settled())

    _ = bench.browser.press(.up)
    _ = bench.browser.press(.up)
    #expect(bench.selected == "sub")
    await bench.rest()

    #expect(bench.shown == "a.txt")
    #expect(source.readPaths == ["/repo/a.txt"])
  }

  @Test func escClosesThePreviewAndIsLeftAloneWithoutOne() async throws {
    let bench = await FilePreviewBench.loaded()
    #expect(!bench.browser.press(.escape))
    try bench.click("a.txt")

    #expect(bench.browser.press(.escape))
    #expect(bench.shown == nil)
    #expect(bench.selected == "a.txt")
    #expect(!bench.browser.press(.escape))
  }

  @Test func keysGoOnFromTheNearestFolderShownWhenTheSelectedRowIsHidden() async throws {
    let bench = await FilePreviewBench.loaded()
    bench.model.syncSelection(toOpenFile: URL(filePath: "/repo/sub/deeper/leaf.txt"))
    #expect(bench.browser.press(.down))
    #expect(bench.selected == ".env")
  }

  @Test func anEmptyFolderHasNothingToSelect() async {
    let source = InMemoryFileSystemSource()
    source.addDirectory("/repo")
    let bench = await FilePreviewBench.loaded(source)
    _ = bench.browser.press(.down)
    #expect(bench.model.selectedURL == nil)
  }

  private struct Explorer {
    let bench: FilePreviewBench
    let hosted: HostedView
    let outside: NSTextView
  }

  private static func hosted(
    _ source: InMemoryFileSystemSource = FilePreviewBench.tree(), importer: FileExplorerImporter? = .local
  ) async throws -> Explorer {
    let bench = FilePreviewBench(source: source, root: FilePreviewBench.root)
    let hosted = HostedView(
      HStack(spacing: 0) {
        FileExplorerPanel(
          rootURL: FilePreviewBench.root, source: source, preview: bench.preview, importer: importer, onClose: {})
        OutsideEditor()
      }
      .safeAreaInset(edge: .trailing, spacing: 0) { FilePreviewPane(preview: bench.preview) },
      size: CGSize(width: 1200, height: 400))
    let outside = try await hosted.first(NSTextView.self)
    _ = try await hosted.first(NSScrollView.self)
    await HostedView.nextRunLoopTurn()
    return Explorer(bench: bench, hosted: hosted, outside: outside)
  }

  private struct ExplorerBesideTerminal {
    let bench: FilePreviewBench
    let hosted: HostedView
    let terminal: StandInTerminal.Surface
  }

  /// The explorer, docked as beside a local terminal, which has the keyboard.
  private static func besideTerminal() async throws -> ExplorerBesideTerminal {
    let source = FilePreviewBench.tree()
    let bench = FilePreviewBench(source: source, root: FilePreviewBench.root)
    let hosted = HostedView(
      StandInTerminal().safeAreaInset(edge: .leading, spacing: 0) {
        FileExplorerPanel(rootURL: FilePreviewBench.root, source: source, preview: bench.preview, onClose: {})
      }, size: CGSize(width: 900, height: 400))
    let terminal = try await hosted.first(StandInTerminal.Surface.self)
    _ = try await hosted.first(NSScrollView.self)
    await hosted.settle()
    hosted.window.makeFirstResponder(terminal)
    await hosted.settle()
    try #require(hosted.window.firstResponder === terminal)
    return ExplorerBesideTerminal(bench: bench, hosted: hosted, terminal: terminal)
  }

  private static let rowHeight: CGFloat = 21

  /// Rows start under the 38 pt header, its divider and 4 pt of padding.
  private static func row(_ index: Int) -> CGPoint {
    let firstRowCenter: CGFloat = 53
    return CGPoint(x: 120, y: firstRowCenter + CGFloat(index) * rowHeight)
  }

  /// Clicks a row and waits until the tree has the keyboard.
  private static func click(_ index: Int, _ explorer: Explorer) async throws {
    try explorer.hosted.click(at: row(index))
    let hasKeyboard = await explorer.hosted.eventually {
      explorer.hosted.window.firstResponder is NSView && explorer.hosted.window.firstResponder !== explorer.outside
    }
    try #require(hasKeyboard)
  }

  /// SwiftUI may hand a key on a turn later, so the rest starts with it.
  private static func showsOnceRested(_ name: String, _ explorer: Explorer) async -> Bool {
    await showsOnceRested(name, explorer.bench, explorer.hosted)
  }

  private static func showsOnceRested(_ name: String, _ bench: FilePreviewBench, _ hosted: HostedView) async -> Bool {
    #expect(await hosted.eventually { bench.preview.isResting })
    await bench.rest()
    return await hosted.eventually { bench.shown == name }
  }

  private static func shows(_ name: String?, _ explorer: Explorer) async -> Bool {
    await explorer.hosted.eventually { explorer.bench.shown == name }
  }

  @Test(.dependencies, .keyWindow) func aRealClickPreviewsAndTheArrowKeysGoOnFromThere() async throws {
    let explorer = try await Self.hosted()
    defer { explorer.hosted.close() }

    try await Self.click(2, explorer)
    #expect(await Self.shows("a.txt", explorer))
    #expect(explorer.bench.openedInTabs.isEmpty)
    let responder = explorer.hosted.window.firstResponder

    try explorer.hosted.press(.down)
    #expect(await Self.showsOnceRested("b.txt", explorer))
    #expect(await explorer.bench.settled())
    await HostedView.nextRunLoopTurn()
    #expect(explorer.hosted.window.firstResponder === responder)

    try explorer.hosted.press(.up)
    try explorer.hosted.press(.up)
    #expect(await Self.showsOnceRested(".env", explorer))

    try explorer.hosted.press(.escape)
    #expect(await Self.shows(nil, explorer))
  }

  @Test(.dependencies, .keyWindow) func aKeyHeldDownGoesOnMoving() async throws {
    let explorer = try await Self.hosted()
    defer { explorer.hosted.close() }
    try await Self.click(1, explorer)

    try explorer.hosted.hold(.down, repeats: 1)

    #expect(await explorer.hosted.eventually { explorer.bench.preview.isResting })
    #expect(await Self.showsOnceRested("b.txt", explorer))
  }

  @Test(.dependencies, .keyWindow, arguments: [0, 2])
  func aClickOnARowTakesTheKeyboardFromTheTerminal(row: Int) async throws {
    let explorer = try await Self.besideTerminal()
    defer { explorer.hosted.close() }

    try explorer.hosted.click(at: Self.row(row))
    await explorer.hosted.settle()
    #expect(explorer.hosted.window.firstResponder !== explorer.terminal)
    try explorer.hosted.press(.down)
    try explorer.hosted.press(.down)

    #expect(await explorer.hosted.eventually { explorer.bench.preview.isResting })
  }

  @Test(.dependencies, .keyWindow) func selectingTerminalTextReleasedOverARowLeavesTheExplorerAlone() async throws {
    let explorer = try await Self.besideTerminal()
    defer { explorer.hosted.close() }

    try explorer.hosted.drag(from: CGPoint(x: 600, y: 300), to: Self.row(2))
    await explorer.hosted.settle()

    #expect(explorer.hosted.window.firstResponder === explorer.terminal)
    #expect(explorer.bench.shown == nil)
  }

  @Test(.dependencies, .keyWindow) func pastingIntoTheExplorerCopiesTheFilesIn() async throws {
    let pasteboard = StandInPasteboard()
    defer { pasteboard.remove() }
    let file = URL(filePath: "/elsewhere/new.txt")
    pasteboard.put(file)
    let imported = LockIsolated<[URL]>([])
    let importer = FileExplorerImporter { urls, _ in
      imported.withValue { $0 += urls }
      return urls.map(\.lastPathComponent)
    }
    let explorer = try await Self.hosted(importer: importer)
    defer { explorer.hosted.close() }
    try await Self.click(2, explorer)

    #expect(NSApp.sendAction(#selector(NSText.paste(_:)), to: explorer.hosted.window.firstResponder, from: nil))

    #expect(await explorer.hosted.eventually { !imported.value.isEmpty })
    #expect(imported.value == [file])
  }

  @Test(.dependencies, .keyWindow) func aRealDoubleClickOpensTheFileOnce() async throws {
    let explorer = try await Self.hosted()
    defer { explorer.hosted.close() }
    try explorer.hosted.click(at: Self.row(2), count: 2)
    #expect(
      await explorer.hosted.eventually { explorer.bench.openedInTabs == ["a.txt"] })
    #expect(await Self.shows(nil, explorer))
  }

  @Test(.dependencies, .keyWindow) func theKeysWorkWithoutAnImporterToo() async throws {
    let explorer = try await Self.hosted(importer: nil)
    defer { explorer.hosted.close() }
    try await Self.click(1, explorer)
    #expect(await Self.shows(".env", explorer))
    try explorer.hosted.press(.down)
    #expect(await Self.showsOnceRested("a.txt", explorer))
  }

  @Test(.dependencies, .keyWindow) func aFileAKeyReachedIsForgottenWhenTheExplorerGoesAway() async throws {
    let source = FilePreviewBench.tree()
    let bench = FilePreviewBench(source: source, root: FilePreviewBench.root)
    let visibility = ExplorerVisibility()
    let hosted = HostedView(
      HideableExplorer(visibility: visibility, source: source, preview: bench.preview),
      size: CGSize(width: 400, height: 400))
    defer { hosted.close() }
    _ = try await hosted.first(NSScrollView.self)
    await HostedView.nextRunLoopTurn()
    try hosted.click(at: Self.row(2))
    #expect(await hosted.eventually { bench.shown == "a.txt" })
    try hosted.press(.down)
    #expect(await hosted.eventually { bench.preview.isResting })

    visibility.isShown = false

    #expect(await hosted.eventually { !bench.preview.isResting })
    #expect(bench.shown == "a.txt")
  }

  @Test(.dependencies, .keyWindow) func keysTypedElsewhereNeverMoveTheExplorer() async throws {
    let explorer = try await Self.hosted()
    defer { explorer.hosted.close() }
    try await Self.click(2, explorer)
    #expect(await Self.shows("a.txt", explorer))
    explorer.hosted.window.makeFirstResponder(explorer.outside)
    explorer.outside.string = "one\ntwo"
    explorer.outside.setSelectedRange(NSRange(location: 0, length: 0))

    try explorer.hosted.press(.down)
    #expect(await explorer.hosted.eventually { explorer.outside.selectedRange().location == 4 })
    #expect(!explorer.bench.preview.isResting)
    #expect(explorer.bench.shown == "a.txt")
    try explorer.hosted.press(.character("x"))
    #expect(await explorer.hosted.eventually { explorer.outside.string == "one\nxtwo" })
    try explorer.hosted.press(.returnKey)
    #expect(explorer.bench.openedInTabs.isEmpty)
  }

  @Test(.dependencies, .keyWindow) func aKeyScrollsTheSelectionIntoView() async throws {
    let source = InMemoryFileSystemSource()
    for number in 10..<90 { source.addFile("/repo/file\(number).txt", "\(number)") }
    let explorer = try await Self.hosted(source)
    defer { explorer.hosted.close() }
    try await Self.click(0, explorer)
    #expect(await Self.shows("file10.txt", explorer))
    let tree = try #require(
      explorer.hosted.views(NSScrollView.self).first { $0.documentView?.frame.height ?? 0 > 1_000 })
    #expect(tree.contentView.bounds.minY <= 0)

    for _ in 0..<40 { try explorer.hosted.press(.down) }

    #expect(
      await explorer.hosted.eventually {
        tree.contentView.bounds.intersects(CGRect(x: 0, y: 4 + 40 * Self.rowHeight, width: 10, height: Self.rowHeight))
      }, "scrolled to \(tree.contentView.bounds)")
    #expect(await Self.showsOnceRested("file50.txt", explorer))
  }
}

@MainActor
@Observable
private final class ExplorerVisibility {
  var isShown = true

  nonisolated deinit {}
}

private struct HideableExplorer: View {
  let visibility: ExplorerVisibility
  let source: InMemoryFileSystemSource
  let preview: FilePreview

  var body: some View {
    if visibility.isShown {
      FileExplorerPanel(rootURL: FilePreviewBench.root, source: source, preview: preview, onClose: {})
    }
  }
}

/// Never wakes anyone, and remembers until when they asked to sleep.
private nonisolated final class DeadlineClock: Clock {
  struct Instant: InstantProtocol {
    var offset: Duration = .zero
    func advanced(by duration: Duration) -> Self { Self(offset: offset + duration) }
    func duration(to other: Self) -> Duration { other.offset - offset }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
  }

  let deadlines = LockIsolated<[Duration]>([])
  var now: Instant { Instant() }
  var minimumResolution: Duration { .zero }

  func sleep(until deadline: Instant, tolerance: Duration?) async throws {
    deadlines.withValue { $0.append(deadline.offset) }
    try await Task.never()
  }
}

/// Stands in for the general pasteboard, so a test leaves the user's clipboard alone.
@MainActor
private final class StandInPasteboard {
  private let pasteboard = NSPasteboard(name: NSPasteboard.Name("net.ninjaapps.kage.tests.\(UUID().uuidString)"))
  private let method = class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general))!
  private let original: IMP

  nonisolated deinit {}

  init() {
    original = method_getImplementation(method)
    let pasteboard = pasteboard
    let general: @convention(block) (AnyObject) -> NSPasteboard = { _ in pasteboard }
    method_setImplementation(method, imp_implementationWithBlock(general))
  }

  func put(_ file: URL) {
    pasteboard.clearContents()
    pasteboard.writeObjects([file as NSURL])
  }

  func remove() {
    method_setImplementation(method, original)
    pasteboard.releaseGlobally()
  }
}

private struct OutsideEditor: NSViewRepresentable {
  func makeNSView(context: Context) -> NSTextView {
    let view = NSTextView(frame: .zero)
    view.isEditable = true
    return view
  }

  func updateNSView(_ view: NSTextView, context: Context) {}
}
