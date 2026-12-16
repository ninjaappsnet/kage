import AppKit
import DependenciesTestSupport
import Foundation
import Sharing
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct FilePreviewTests {
  enum Machine: CaseIterable {
    case thisMac
    case remoteHost
  }

  private static let png = Data(
    base64Encoded:
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

  private static let files: [(name: String, data: Data)] = [
    ("notes.txt", Data("hello".utf8)),
    ("main.swift", Data("let x = 1\n".utf8)),
    ("README.md", Data("# Title".utf8)),
    ("page.html", Data("<h1>Hi</h1>".utf8)),
    ("pic.png", png),
    ("doc.pdf", Data("%PDF-1.4".utf8)),
    ("blob.bin", Data([0x50, 0x00, 0x01])),
    ("big.log", Data(repeating: 0x61, count: FileViewerFileType.maxEditableBytes + 1)),
    ("empty.txt", Data()),
  ]

  private static func bench(on machine: Machine) async throws -> (bench: FilePreviewBench, remove: () -> Void) {
    switch machine {
    case .thisMac:
      let root = FileManager.default.temporaryDirectory.appending(
        path: "file-preview-\(UUID().uuidString)", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
      for file in files { try file.data.write(to: root.appending(path: file.name)) }
      let bench = FilePreviewBench(source: LocalFileSystemSource(), root: root)
      await bench.model.reload()
      return (bench, { try? FileManager.default.removeItem(at: root) })
    case .remoteHost:
      let source = InMemoryFileSystemSource()
      for file in files { source.addFile("/repo/\(file.name)", data: file.data) }
      return (await FilePreviewBench.loaded(source), {})
    }
  }

  @Test(arguments: Machine.allCases)
  func aClickShowsAFileOfAnyTypeAsTheViewerDoesAndOpensNoTab(on machine: Machine) async throws {
    let (bench, remove) = try await Self.bench(on: machine)
    defer { remove() }
    #expect(bench.model.rows.count == Self.files.count)
    for file in Self.files {
      let node = try bench.node(file.name)
      let viewer = FileViewerModel(source: bench.source)
      await viewer.open(node.url)

      try bench.click(file.name)
      #expect(await bench.settled())

      let preview = bench.preview.viewer
      #expect(bench.shown == file.name)
      #expect(preview.loadState == viewer.loadState, "\(file.name)")
      #expect(preview.text == viewer.text)
      #expect(preview.mediaData == viewer.mediaData)
      #expect(preview.mode == viewer.mode)
      #expect(preview.isMarkdown == viewer.isMarkdown)
      #expect(preview.isHTML == viewer.isHTML)
      #expect(preview.language == viewer.language)
    }
    #expect(bench.openedInTabs.isEmpty)
  }

  @Test func theFirstClickReadsWithoutWaitingForASecondOne() async throws {
    let source = FilePreviewBench.tree()
    let bench = await FilePreviewBench.loaded(source)

    try bench.click("a.txt")

    #expect(bench.shown == "a.txt")
    #expect(bench.preview.viewer.loadState == .loading)
    #expect(bench.selected == "a.txt")
    #expect(await bench.settled())
    #expect(bench.preview.viewer.text == "a")
  }

  @Test func theNextClickReplacesTheFileInTheSamePane() async throws {
    let bench = await FilePreviewBench.loaded()
    let viewer = bench.preview.viewer
    try bench.click("a.txt")
    #expect(await bench.settled())

    try bench.click("b.txt")
    #expect(bench.shown == "b.txt")
    #expect(viewer.text.isEmpty)
    #expect(await bench.settled())

    #expect(bench.preview.viewer === viewer)
    #expect(viewer.text == "b")
    #expect(bench.openedInTabs.isEmpty)
  }

  @Test func clickingTheFileOnScreenAgainDoesNotReadItAgain() async throws {
    let source = FilePreviewBench.tree()
    let bench = await FilePreviewBench.loaded(source)
    try bench.click("a.txt")
    #expect(await bench.settled())

    try bench.click("a.txt")
    #expect(bench.preview.viewer.loadState == .loaded)
    #expect(await bench.settled())
    #expect(source.readPaths == ["/repo/a.txt"])
  }

  @Test func clickingAFileThatCouldNotBeReadTriesAgain() async throws {
    let source = FilePreviewBench.tree()
    let bench = await FilePreviewBench.loaded(source)
    source.setFailure(.connection("Host unreachable"))
    try bench.click("a.txt")
    #expect(await bench.settled())
    #expect(bench.preview.viewer.loadState == .unreadable("Host unreachable"))

    source.setFailure(nil)
    try bench.click("a.txt")
    #expect(await bench.settled())
    #expect(bench.preview.viewer.text == "a")
  }

  @Test func aPreviewNeverWrites() async throws {
    let source = FilePreviewBench.tree()
    source.addFile("/repo/README.md", "# Title")
    let bench = await FilePreviewBench.loaded(source)
    for name in ["a.txt", "README.md"] {
      let before = source.contents(of: "/repo/\(name)")
      try bench.click(name)
      #expect(await bench.settled())
      let viewer = bench.preview.viewer
      viewer.text = "changed"
      viewer.mode = .raw

      #expect(!viewer.isEditable)
      #expect(!viewer.isDirty)
      await viewer.save()
      await viewer.overwriteSave()
      _ = viewer.saveBeforeClose()
      #expect(source.contents(of: "/repo/\(name)") == before)
    }
  }

  @Test func closingShowsNothingAndOpensNoTab() async throws {
    let bench = await FilePreviewBench.loaded()
    try bench.click("a.txt")
    #expect(await bench.settled())

    bench.preview.close()

    #expect(bench.shown == nil)
    #expect(bench.preview.viewer.loadState == .empty)
    #expect(bench.openedInTabs.isEmpty)
    #expect(bench.selected == "a.txt")
  }

  @Test func openInTabDoesWhatADoubleClickDoes() async throws {
    let byButton = await FilePreviewBench.loaded()
    try byButton.click("a.txt")
    #expect(await byButton.settled())
    byButton.preview.openShownFileInTab()

    let byDoubleClick = await FilePreviewBench.loaded()
    try byDoubleClick.doubleClick("a.txt")

    for bench in [byButton, byDoubleClick] {
      #expect(bench.openedInTabs == ["a.txt"])
      #expect(bench.shown == nil)
    }
  }

  @Test func selectingTheRowOfATabOpensNoPreview() async throws {
    let source = FilePreviewBench.tree()
    let bench = await FilePreviewBench.loaded(source)

    bench.model.syncSelection(toOpenFile: try bench.node("a.txt").url)
    await bench.rest()

    #expect(bench.selected == "a.txt")
    #expect(bench.shown == nil)
    #expect(source.readPaths.isEmpty)
  }

  @Test func aWorktreeKeepsItsOwnPreview() throws {
    let previews = FilePreviews()
    func preview(_ path: String) -> FilePreview {
      previews.preview(for: .local(WorktreeID(path)), source: LocalFileSystemSource()) { _ in true }
    }
    #expect(preview("/one") === preview("/one"))
    #expect(preview("/one") !== preview("/two"))
  }

  @Test func thePaneIsWidenedByDraggingItsLeftEdgeWithinLimits() {
    #expect(FilePreviewWidth.dragged(from: 500, by: -100) == 600)
    #expect(FilePreviewWidth.dragged(from: 500, by: 100) == 400)
    #expect(FilePreviewWidth.dragged(from: 500, by: 10_000) == FilePreviewWidth.minimum)
    #expect(FilePreviewWidth.dragged(from: 500, by: -10_000) == FilePreviewWidth.maximum)
  }

  @Test func thePaneNeverTakesMoreThanHalfTheRoomDownToItsMinimum() {
    #expect(FilePreviewWidth.shown(480, available: 1400) == 480)
    #expect(FilePreviewWidth.shown(1000, available: 1400) == 700)
    #expect(FilePreviewWidth.shown(480, available: 400) == FilePreviewWidth.minimum)
  }

  @Test(.dependencies, .keyWindow) func theExplorerDoesNotCountAsRoomForThePane() async throws {
    @Shared(.appStorage("fileExplorerVisible")) var isExplorerVisible = false
    @Shared(.appStorage("fileExplorerWidth")) var explorerWidth = 260.0
    $isExplorerVisible.withLock { $0 = true }
    $explorerWidth.withLock { $0 = 260 }
    let bench = await FilePreviewBench.loaded()
    let detail = HostedView(
      Color.clear.modifier(FilePreviewInset(preview: bench.preview)), size: CGSize(width: 1100, height: 600))
    defer { detail.close() }
    try bench.click("a.txt")
    let text = try await detail.first(NSTextView.self)

    #expect(await detail.eventually { text.enclosingScrollView?.frame.width == 420 })
    $isExplorerVisible.withLock { $0 = false }
    #expect(await detail.eventually { text.enclosingScrollView?.frame.width == 480 })
  }

  private static func pane(_ bench: FilePreviewBench) -> HostedView {
    HostedView(
      Color.clear.safeAreaInset(edge: .trailing, spacing: 0) { FilePreviewPane(preview: bench.preview) },
      size: CGSize(width: 1400, height: 600))
  }

  @Test(.dependencies, .keyWindow) func thePaneShowsTextThatCannotBeEditedAndTakesNoFocus() async throws {
    let bench = await FilePreviewBench.loaded()
    let pane = Self.pane(bench)
    defer { pane.close() }
    let responder = pane.window.firstResponder
    #expect(pane.views(NSTextView.self).isEmpty)

    try bench.click("a.txt")
    let text = try await pane.first(NSTextView.self)
    #expect(text.string == "a")
    #expect(!text.isEditable)
    #expect(text.isSelectable)
    await HostedView.nextRunLoopTurn()
    #expect(pane.window.firstResponder === responder)
  }

  @Test(.dependencies, .keyWindow) func escInThePaneClosesIt() async throws {
    let bench = await FilePreviewBench.loaded()
    let pane = Self.pane(bench)
    defer { pane.close() }
    try bench.click("a.txt")
    let text = try await pane.first(NSTextView.self)
    pane.window.makeFirstResponder(text)

    try pane.press(.escape)

    #expect(await pane.eventually { bench.shown == nil })
    #expect(
      await pane.eventually { pane.views(NSTextView.self).isEmpty })
  }

  @Test(.dependencies, .keyWindow) func escClosesARenderedPreviewThatWasClicked() async throws {
    let source = FilePreviewBench.tree()
    source.addFile("/repo/README.md", "# Title")
    let bench = await FilePreviewBench.loaded(source)
    let pane = Self.pane(bench)
    defer { pane.close() }
    try bench.click("README.md")
    #expect(await bench.settled())
    #expect(await pane.eventually { !bench.preview.viewer.isPreparingContent })

    try pane.click(at: CGPoint(x: 1100, y: 400))
    #expect(await pane.eventually { pane.window.firstResponder is NSView })
    try pane.press(.escape)

    #expect(await pane.eventually { bench.shown == nil })
  }

  private struct BesideTerminal {
    let bench: FilePreviewBench
    let pane: HostedView
    let terminal: StandInTerminal.Surface

    var terminalHasKeyboard: Bool { pane.window.firstResponder === terminal }
  }

  /// A preview of `name` beside a terminal that has the keyboard.
  private static func besideTerminal(
    _ name: String, source: InMemoryFileSystemSource = FilePreviewBench.tree()
  ) async throws -> BesideTerminal {
    let bench = await FilePreviewBench.loaded(source)
    let pane = HostedView(
      StandInTerminal().modifier(FilePreviewInset(preview: bench.preview)), size: CGSize(width: 1400, height: 600))
    let terminal = try await pane.first(StandInTerminal.Surface.self)
    pane.window.makeFirstResponder(terminal)
    try bench.click(name)
    #expect(await bench.settled())
    #expect(await pane.eventually { !bench.preview.viewer.isPreparingContent })
    await pane.settle()
    let beside = BesideTerminal(bench: bench, pane: pane, terminal: terminal)
    try #require(beside.terminalHasKeyboard)
    return beside
  }

  @Test(.dependencies, .keyWindow) func thePaneSitsRightOfTheTerminal() async throws {
    let beside = try await Self.besideTerminal("a.txt")
    defer { beside.pane.close() }
    let text = try await beside.pane.first(NSTextView.self)
    #expect(text.convert(text.bounds, to: nil).minX > 700)
  }

  @Test(.dependencies, .keyWindow, arguments: ["a.txt", "README.md"])
  func selectingTerminalTextReleasedOverThePreviewLeavesTheKeyboardInTheTerminal(_ name: String) async throws {
    let source = FilePreviewBench.tree()
    source.addFile("/repo/README.md", "# Title")
    let beside = try await Self.besideTerminal(name, source: source)
    defer { beside.pane.close() }

    try beside.pane.drag(from: CGPoint(x: 300, y: 300), to: CGPoint(x: 1200, y: 300))
    await beside.pane.settle()

    #expect(beside.terminalHasKeyboard, "it went to \(String(describing: beside.pane.window.firstResponder))")
  }

  @Test(.dependencies, .keyWindow, arguments: [-120, 60])
  func resizingThePaneLeavesTheKeyboardInTheTerminal(by distance: CGFloat) async throws {
    let beside = try await Self.besideTerminal("a.txt")
    defer { beside.pane.close() }
    let scroll = try #require(try await beside.pane.first(NSTextView.self).enclosingScrollView)
    let before = scroll.frame.width
    let edge = 1400 - before - 4

    try beside.pane.drag(from: CGPoint(x: edge, y: 300), to: CGPoint(x: edge + distance, y: 300))

    #expect(await beside.pane.eventually { abs(scroll.frame.width - before + distance) <= 4 })
    await beside.pane.settle()
    #expect(beside.terminalHasKeyboard)
  }

  enum PaneButton: CaseIterable {
    case close
    case openInTab

    /// The header's buttons, from its right edge.
    var point: CGPoint {
      switch self {
      case .close: CGPoint(x: 1382, y: 19)
      case .openInTab: CGPoint(x: 1357, y: 19)
      }
    }
  }

  @Test(.dependencies, .keyWindow, arguments: PaneButton.allCases)
  func aButtonOfThePaneDoesWhatItSaysAndLeavesTheKeyboard(_ button: PaneButton) async throws {
    let beside = try await Self.besideTerminal("a.txt")
    defer { beside.pane.close() }

    try beside.pane.click(at: button.point)

    #expect(await beside.pane.eventually { beside.bench.shown == nil })
    #expect(beside.bench.openedInTabs == (button == .openInTab ? ["a.txt"] : []))
    await beside.pane.settle()
    #expect(beside.terminalHasKeyboard)
  }

  @Test(.dependencies, .keyWindow) func thePaneIsResizedByItsEdge() async throws {
    let bench = await FilePreviewBench.loaded()
    let pane = Self.pane(bench)
    defer { pane.close() }
    try bench.click("a.txt")
    let text = try await pane.first(NSTextView.self)
    let scroll = try #require(text.enclosingScrollView)
    let before = scroll.frame.width
    let edge = 1400 - before - 4

    pane.send([
      try pane.mouseEvent(.leftMouseDown, at: CGPoint(x: edge, y: 300), clickCount: 1),
      try pane.mouseEvent(.leftMouseDragged, at: CGPoint(x: edge - 40, y: 300), clickCount: 1),
      try pane.mouseEvent(.leftMouseDragged, at: CGPoint(x: edge - 100, y: 300), clickCount: 1),
      try pane.mouseEvent(.leftMouseUp, at: CGPoint(x: edge - 100, y: 300), clickCount: 1),
    ])

    #expect(
      await pane.eventually { abs(scroll.frame.width - before - 100) <= 4 }, "was \(before), is \(scroll.frame.width)")
  }

  private static let manyLines = (1...120_000).map { "line \($0) of a large file" }.joined(separator: "\n")

  @Test(.dependencies, .keyWindow) func aLargeFileIsLaidOutOnlyAsFarAsItIsShown() async throws {
    let source = FilePreviewBench.tree()
    source.addFile("/repo/large.txt", Self.manyLines)
    let bench = await FilePreviewBench.loaded(source)
    let pane = Self.pane(bench)
    defer { pane.close() }
    let work = TextLayoutWork(on: Self.manyLines)
    defer { work.stop() }

    try bench.click("large.txt")
    let text = try await pane.first(NSTextView.self)

    #expect(text.string.utf16.count == Self.manyLines.utf16.count)
    #expect(await pane.eventually { work.glyphCount > 0 })
    #expect((1..<Self.manyLines.utf16.count / 10).contains(work.glyphCount), "laid out \(work.glyphCount) glyphs")
  }

  @Test(.dependencies, .keyWindow) func aTabsEditorLaysOutALargeFileOnlyAsFarAsItIsShown() async throws {
    let source = InMemoryFileSystemSource()
    source.addFile("/repo/large.txt", Self.manyLines)
    let model = FileViewerModel(source: source)
    await model.open(URL(filePath: "/repo/large.txt"))
    let tab = HostedView(FileViewerTabView(model: model), size: CGSize(width: 900, height: 600))
    defer { tab.close() }
    let work = TextLayoutWork(on: Self.manyLines)
    defer { work.stop() }

    let text = try await tab.first(NSTextView.self)

    #expect(text.isEditable)
    #expect(await tab.eventually { work.glyphCount > 0 })
    #expect((1..<Self.manyLines.utf16.count / 10).contains(work.glyphCount), "laid out \(work.glyphCount) glyphs")
  }

  /// Source just below the size that still gets colors.
  private static let source = (1...9_000).map { "let x\($0) = \"v\($0)\" // c" }.joined(separator: "\n")

  private static func colors(_ text: NSTextView) -> Set<NSColor> {
    var colors: Set<NSColor> = []
    guard let storage = text.textStorage else { return colors }
    storage.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: storage.length)) { color, _, _ in
      if let color = color as? NSColor { colors.insert(color) }
    }
    return colors
  }

  @Test(.dependencies, .keyWindow) func aSourceFileIsColoredInOneEdit() async throws {
    let source = FilePreviewBench.tree()
    source.addFile("/repo/main.swift", Self.source)
    let bench = await FilePreviewBench.loaded(source)
    let pane = Self.pane(bench)
    defer { pane.close() }
    try bench.click("main.swift")
    let text = try await pane.first(NSTextView.self)
    let edits = TextEdits { $0.length == Self.source.utf16.count }
    defer { edits.stop() }

    #expect(await pane.eventually { Self.colors(text).count > 2 })
    #expect(edits.count < 10, "\(edits.count) edits")
    #expect(text.string == Self.source)
  }

  @Test(.dependencies, .keyWindow) func aFileLeftBeforeItIsColoredCostsNothingMore() async throws {
    let source = FilePreviewBench.tree()
    source.addFile("/repo/main.swift", Self.source)
    let bench = await FilePreviewBench.loaded(source)
    let pane = Self.pane(bench)
    defer { pane.close() }
    try bench.click("main.swift")
    let left = try #require(try await pane.first(NSTextView.self).textStorage)
    let edits = TextEdits { $0 === left }
    defer { edits.stop() }

    try bench.click("a.txt")
    #expect(await pane.eventually { pane.views(NSTextView.self).first?.string == "a" })
    try bench.click("main.swift")
    let again = { pane.views(NSTextView.self).first { $0.textStorage !== left } }
    #expect(await pane.eventually { again().map { Self.colors($0).count > 2 } ?? false })

    #expect(edits.count <= 1, "\(edits.count) edits, one of which empties it")
  }

  @Test(.dependencies, .keyWindow) func typingInATabIsColoredToo() async throws {
    let source = InMemoryFileSystemSource()
    source.addFile("/repo/main.swift", "let x = 1\n")
    let model = FileViewerModel(source: source)
    await model.open(URL(filePath: "/repo/main.swift"))
    let tab = HostedView(FileViewerTabView(model: model), size: CGSize(width: 900, height: 600))
    defer { tab.close() }
    let text = try await tab.first(NSTextView.self)
    #expect(await tab.eventually { Self.colors(text).count > 1 })
    let before = Self.colors(text)

    text.insertText("// a note", replacementRange: NSRange(location: 10, length: 0))

    #expect(await tab.eventually { Self.colors(text).subtracting(before).count == 1 })
    #expect(model.text == "let x = 1\n// a note")
  }
}
