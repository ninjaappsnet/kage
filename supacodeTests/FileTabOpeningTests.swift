import AppKit
import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct FileTabOpeningTests {
  @Test func aDoubleClickPreviewsThenOpensOneTabAndClosesThePreview() async throws {
    let bench = await FilePreviewBench.loaded()
    try bench.click("a.txt", count: 1)
    #expect(bench.shown == "a.txt")
    #expect(bench.openedInTabs.isEmpty)

    try bench.click("a.txt", count: 2)
    #expect(bench.openedInTabs == ["a.txt"])
    #expect(bench.shown == nil)
    #expect(bench.selected == "a.txt")
  }

  @Test func twoQuickClicksOnDifferentRowsAreNotADoubleClick() async throws {
    let bench = await FilePreviewBench.loaded()
    try bench.click("a.txt", count: 1)
    try bench.click("b.txt", count: 2)
    #expect(bench.openedInTabs.isEmpty)
    #expect(bench.shown == "b.txt")
  }

  @Test func returnOpensTheSelectedFileAndClosesThePreview() async throws {
    let bench = await FilePreviewBench.loaded()
    try bench.click("a.txt")
    #expect(await bench.settled())
    #expect(bench.browser.press(.returnKey))
    #expect(bench.openedInTabs == ["a.txt"])
    #expect(bench.shown == nil)
  }

  @Test func returnBeforeTheSelectionRestedOpensTheTabOnly() async throws {
    let source = FilePreviewBench.tree()
    let bench = await FilePreviewBench.loaded(source)
    _ = bench.browser.press(.up)
    #expect(bench.browser.press(.returnKey))
    await bench.rest()
    #expect(bench.openedInTabs == ["b.txt"])
    #expect(bench.shown == nil)
    #expect(source.readPaths.isEmpty)
  }

  @Test func returnWithNothingSelectedOpensNothing() async {
    let bench = await FilePreviewBench.loaded()
    #expect(!bench.browser.press(.returnKey))
    #expect(bench.openedInTabs.isEmpty)
  }

  @Test func thePreviewStaysWhenTheFileCannotGetATab() async throws {
    let bench = await FilePreviewBench.loaded(canOpenTabs: false)
    try bench.doubleClick("a.txt")
    #expect(bench.shown == "a.txt")
  }

  @Test func aDoubleClickOnAFolderOpensNoTab() async throws {
    let bench = await FilePreviewBench.loaded()
    try bench.doubleClick("sub")
    #expect(bench.openedInTabs.isEmpty)
    #expect(bench.shown == nil)
  }

  @Test func theClickCountComesFromAMouseEventOnly() throws {
    func mouse(_ count: Int) -> NSEvent? {
      NSEvent.mouseEvent(
        with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        eventNumber: 0, clickCount: count, pressure: 0)
    }
    let key = NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
      characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)
    #expect(FileExplorerBrowser.clickCount(of: mouse(1)) == 1)
    #expect(FileExplorerBrowser.clickCount(of: mouse(2)) == 2)
    #expect(FileExplorerBrowser.clickCount(of: key) == 1)
    #expect(FileExplorerBrowser.clickCount(of: nil) == 1)
  }

  private struct Harness {
    let manager: WorktreeTerminalManager
    let store: StoreOf<AppFeature>
    let worktree: Worktree

    var layout: PaneLayout? { store.withState { $0.terminals.layouts[id: worktree.id]?.layout } }

    var fileTabs: [String] {
      (layout?.panes ?? []).flatMap(\.tabs).compactMap {
        guard case .fileViewer(let state) = $0.content.state else { return nil }
        return state.fileURL.lastPathComponent
      }
    }

    var shownFile: String? { manager.selectedViewerFileURL(for: worktree.id)?.lastPathComponent }
  }

  private static func harness(
    withTerminal: Bool = true, folder: URL = URL(fileURLWithPath: "/tmp/repo/wt-files")
  ) async -> Harness {
    let worktree = Worktree(
      id: WorktreeID(folder.path(percentEncoded: false)),
      name: "wt-files",
      detail: "detail",
      workingDirectory: folder,
      repositoryRootURL: folder.deletingLastPathComponent()
    )
    var repositories = RepositoriesFeature.State()
    repositories.repositories = [
      Repository(
        id: RepositoryID(worktree.repositoryRootURL.path(percentEncoded: false)),
        rootURL: worktree.repositoryRootURL, name: "repo", worktrees: [worktree])
    ]
    repositories.isInitialLoadComplete = true
    repositories.selection = .worktree(worktree.id)
    repositories.reconcileSidebarForTesting()
    let manager = withDependencies {
      $0.settingsFileStorage = .inMemory()
      $0.defaultAppStorage = .inMemory
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime())
    }
    let store = HostableStore.make(
      AppFeature.State(repositories: repositories, settings: SettingsFeature.State()), AppFeature()
    ) {
      $0.uuid = .incrementing
      $0.contentRuntime = ContentRuntime()
      $0[LayoutContentFactory.self] = LayoutContentFactory { request in
        InertTabContent(id: request.contentID, state: request.content)
      }
      $0[ContentSessionKiller.self] = ContentSessionKiller(kill: { _, _ in })
    }
    manager.appStore = store
    if withTerminal {
      var events = manager.eventStream().makeAsyncIterator()
      manager.handleCommand(.createTab(worktree, runSetupScriptIfNew: false, id: UUID(), focusing: false))
      while let event = await events.next() {
        if case .surfaceCreated = event { break }
      }
    }
    return Harness(manager: manager, store: store, worktree: worktree)
  }

  @Test(.dependencies) func aFileOpenInATabIsBroughtToTheFrontInsteadOfOpenedTwice() async {
    let harness = await Self.harness()
    let files = ["a.txt", "b.txt"].map { URL(filePath: "/tmp/repo/wt-files/\($0)") }
    for file in files { #expect(harness.manager.openFileInViewerTab(file, in: harness.worktree)) }
    #expect(harness.fileTabs.sorted() == ["a.txt", "b.txt"])
    #expect(harness.shownFile == "b.txt")

    #expect(harness.manager.openFileInViewerTab(files[0], in: harness.worktree))

    #expect(harness.fileTabs.sorted() == ["a.txt", "b.txt"])
    #expect(harness.shownFile == "a.txt")
  }

  @Test(.dependencies, .keyWindow) func aLocalWorktreesPreviewSitsRightOfTheTerminalAndOpensInItsTabs() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "local-preview-\(UUID().uuidString)/wt-files", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
    let file = folder.appending(path: "a.txt")
    try Data("a on this Mac".utf8).write(to: file)
    let harness = await Self.harness(folder: folder)
    let hosted = HostedView(
      WorktreeDetailView(store: harness.store, terminalManager: harness.manager)
        .environment(GhosttyShortcutManager(runtime: GhosttyRuntime()))
        .environment(CommandKeyObserver())
        .environment(OpenActionIconStore()),
      size: CGSize(width: 1400, height: 600))
    defer { hosted.close() }
    func shownText() -> NSTextView? { hosted.views(NSTextView.self).first { $0.string == "a on this Mac" } }
    let preview = FilePreviews.shared.preview(for: harness.worktree, terminals: harness.manager)

    preview.show(file)

    #expect(await hosted.eventually { shownText() != nil })
    let text = try #require(shownText())
    #expect(!text.isEditable)
    #expect(text.convert(text.bounds, to: nil).minX > 700)
    #expect(harness.fileTabs.isEmpty)

    preview.openInTab(file)

    #expect(harness.fileTabs == ["a.txt"])
    #expect(await hosted.eventually { shownText() == nil })
  }

  @Test(.dependencies) func aWorktreeWithoutATerminalYetSaysItHasNoTab() async {
    let harness = await Self.harness(withTerminal: false)
    #expect(
      !harness.manager.openFileInViewerTab(URL(filePath: "/tmp/repo/wt-files/a.txt"), in: harness.worktree))
  }
}
