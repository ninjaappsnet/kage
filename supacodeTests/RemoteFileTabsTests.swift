import AppKit
import Clocks
import ComposableArchitecture
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct RemoteFileTabsTests {
  private typealias Fixtures = RemoteKagePollingFixtures

  private static let selection = Fixtures.selection
  private static let otherWorktree = RemoteKageSelection(hostID: Fixtures.hostID, worktreeID: "/other/worktree")
  private static let otherMachine = RemoteKageSelection(
    hostID: Fixtures.otherHostID, worktreeID: Fixtures.worktreeID)

  private struct Harness {
    let store: TestStoreOf<RemoteKageFeature>
    let contents: RemoteKageFileContents
    let sources: [UUID: InMemoryFileSystemSource]
    let screens: LockIsolated<[String]>

    var source: InMemoryFileSystemSource { sources[Fixtures.hostID]! }

    func tabs(_ selection: RemoteKageSelection = selection) -> RemoteKageFileTabs {
      store.state.fileTabs[selection] ?? RemoteKageFileTabs()
    }

    var front: String? { tabs().front?.name }

    func content(_ name: String, in selection: RemoteKageSelection = selection) throws -> FileViewerContent {
      let tab = try #require(tabs(selection).tabs.first { $0.name == name }, "no tab \(name)")
      return try #require(contents.content(for: tab.id), "no content behind \(name)")
    }

    @discardableResult
    func open(_ name: String, in selection: RemoteKageSelection = selection) async throws -> FileViewerModel {
      await store.send(.fileTabs(.open(selection, URL(filePath: "/repo/\(name)"))))
      let model = try content(name, in: selection).model
      let isLoaded = await serveEventually(timeout: .seconds(20)) { @MainActor in model.loadState == .loaded }
      try #require(isLoaded, "\(name) is \(model.loadState)")
      return model
    }

    func close(_ name: String) async throws {
      let tab = try #require(tabs().tabs.first { $0.name == name })
      await store.send(.fileTabs(.close(selection, tab.id)))
    }
  }

  private static func harness(confirmClose: ConfirmCloseTabMode = .busy) -> Harness {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.confirmCloseTab = confirmClose }
    let sources = [
      Fixtures.hostID: InMemoryFileSystemSource(), Fixtures.otherHostID: InMemoryFileSystemSource(),
    ]
    for source in sources.values {
      for name in ["a.txt", "b.txt", "c.txt"] { source.addFile("/repo/\(name)", "\(name) on disk") }
    }
    let contents = RemoteKageFileContents { host, _ in sources[host.id]! }
    let screens = LockIsolated<[String]>([])
    var state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host, Fixtures.otherHost]) }
    for hostID in [Fixtures.hostID, Fixtures.otherHostID] {
      state.hostStates[hostID] = RemoteKageFeature.HostState(
        status: .online, lastSnapshot: Fixtures.snapshot(tabs: [Fixtures.tab("t1"), Fixtures.tab("t2")]))
    }
    state.selection = selection
    state.selectedTabByWorktree[selection] = "t1"
    let store = TestStore(initialState: state) {
      RemoteKageFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.continuousClock = ImmediateClock()
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0[RemoteKageFileContents.self] = contents
      $0.remoteKageClient.snapshot = { _ in Fixtures.snapshot(tabs: [Fixtures.tab("t1"), Fixtures.tab("t2")]) }
      $0.remoteKageClient.newTab = { _, _, _, _, _ in }
      $0.remoteKageClient.screen = { _, _, session in
        screens.withValue { $0.append(session) }
        return "$"
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return Harness(store: store, contents: contents, sources: sources, screens: screens)
  }

  @Test(.dependencies) func aFileOpensInFrontOfTheHostsTabWhichStaysAttached() async throws {
    let harness = Self.harness()
    await harness.store.send(.attachTab(Fixtures.key("t1")))
    #expect(harness.store.state.isWatching(Fixtures.key("t1")))

    let model = try await harness.open("a.txt")

    #expect(harness.front == "a.txt")
    #expect(model.text == "a.txt on disk")
    #expect(model.isEditable)
    #expect(harness.store.state.attachedTabs == [Fixtures.key("t1")])
    #expect(harness.store.state.selectedTabByWorktree[Self.selection] == "t1")
    #expect(harness.store.state.shownTab == nil)
    #expect(!harness.store.state.isWatching(Fixtures.key("t1")))
  }

  @Test(.dependencies) func aFileAlreadyOpenComesToTheFrontAndNeverOpensTwice() async throws {
    let harness = Self.harness()
    let first = try await harness.open("a.txt")
    try await harness.open("b.txt")
    #expect(harness.front == "b.txt")

    await harness.store.send(.fileTabs(.open(Self.selection, URL(filePath: "/repo/sub/../a.txt"))))

    #expect(harness.front == "a.txt")
    #expect(harness.tabs().tabs.map(\.name) == ["a.txt", "b.txt"])
    #expect(try harness.content("a.txt").model === first)
    #expect(harness.contents.contents.count == 2)
  }

  @Test(.dependencies) func theSamePathOnAnotherMachineIsAnotherFile() async throws {
    let harness = Self.harness()
    let here = try await harness.open("a.txt")
    let there = try await harness.open("a.txt", in: Self.otherMachine)
    #expect(here !== there)
    there.text = "edited there"
    #expect(here.text == "a.txt on disk")
    #expect(await there.saved())
    #expect(harness.sources[Fixtures.otherHostID]?.contents(of: "/repo/a.txt") == "edited there")
    #expect(harness.source.contents(of: "/repo/a.txt") == "a.txt on disk")
  }

  @Test(.dependencies) func showingAHostTabKeepsTheFileTabBesideIt() async throws {
    let harness = Self.harness()
    try await harness.open("a.txt")
    let tab = try #require(harness.tabs().front)

    await harness.store.send(.selectTab(Self.selection, tabID: "t2"))
    #expect(harness.front == nil)
    #expect(harness.store.state.shownTab == Fixtures.key("t2"))
    #expect(harness.tabs().tabs == [tab])

    await harness.store.send(.fileTabs(.show(Self.selection, tab.id)))
    #expect(harness.front == "a.txt")

    await harness.store.send(.newTab(Self.selection, command: nil))
    #expect(harness.front == nil)
    #expect(harness.tabs().tabs == [tab])
  }

  @Test(.dependencies) func unsavedEditsSurviveShowingAnythingElseAndBack() async throws {
    let harness = Self.harness()
    let model = try await harness.open("a.txt")
    model.text = "edited"

    try await harness.open("b.txt")
    await harness.store.send(.selectTab(Self.selection, tabID: "t2"))
    await harness.store.send(.select(Self.otherWorktree))
    await harness.store.send(.select(nil))
    await harness.store.send(.select(Self.otherMachine))
    try await harness.open("a.txt", in: Self.otherMachine)
    await harness.store.send(.select(Self.selection))
    await harness.store.send(.fileTabs(.open(Self.selection, URL(filePath: "/repo/a.txt"))))

    let back = try harness.content("a.txt").model
    #expect(back === model)
    #expect(back.text == "edited")
    #expect(back.isDirty)
    #expect(await back.saved())
    #expect(harness.source.contents(of: "/repo/a.txt") == "edited")
  }

  @Test(.dependencies) func leavingAWorktreeLeavesItsFileInFront() async throws {
    let harness = Self.harness()
    try await harness.open("a.txt")
    await harness.store.send(.select(nil))
    await harness.store.send(.select(Self.selection))
    #expect(harness.front == "a.txt")
    #expect(harness.screens.value.isEmpty)
  }

  @Test(.dependencies, arguments: [ConfirmCloseTabMode.busy, .never])
  func aTabWithoutEditsClosesAtOnce(_ mode: ConfirmCloseTabMode) async throws {
    let harness = Self.harness(confirmClose: mode)
    try await harness.open("a.txt")
    try await harness.close("a.txt")
    #expect(harness.store.state.pendingFileTabClose == nil)
    #expect(harness.tabs().tabs.isEmpty)
    #expect(harness.contents.contents.isEmpty)
    #expect(harness.store.state.shownTab == Fixtures.key("t1"))
    await harness.store.receive(\.selectTab)
    await harness.store.finish()
    #expect(harness.screens.value == ["supa-t1"])
  }

  @Test(.dependencies) func aTabWithoutEditsAsksWhenThisMacAlwaysConfirms() async throws {
    let harness = Self.harness(confirmClose: .always)
    try await harness.open("a.txt")
    try await harness.close("a.txt")
    #expect(harness.store.state.pendingFileTabClose?.discardsUnsavedWork == false)
    #expect(harness.front == "a.txt")
    await harness.store.send(.fileTabs(.closeAnswered(.close)))
    #expect(harness.tabs().tabs.isEmpty)
  }

  @Test(.dependencies, arguments: ConfirmCloseTabMode.allCases)
  func aTabWithEditsAlwaysAsksAndCancelKeepsIt(_ mode: ConfirmCloseTabMode) async throws {
    let harness = Self.harness(confirmClose: mode)
    let model = try await harness.open("a.txt")
    model.text = "edited"

    try await harness.close("a.txt")
    #expect(harness.store.state.pendingFileTabClose?.discardsUnsavedWork == true)
    #expect(try harness.content("a.txt").model === model)

    await harness.store.send(.fileTabs(.closeAnswered(.cancel)))
    #expect(harness.store.state.pendingFileTabClose == nil)
    #expect(harness.front == "a.txt")
    #expect(model.text == "edited")
    #expect(harness.source.contents(of: "/repo/a.txt") == "a.txt on disk")
  }

  private struct CloseQuestion: View {
    @State var pending: RemoteKageFileTabClose?
    let answers: LockIsolated<[RemoteKageFileTabClose.Answer]>

    var body: some View {
      Color.clear.modifier(
        RemoteKageFileTabCloseAlert(pending: pending) { answer in
          answers.withValue { $0.append(answer) }
          pending = nil
        })
    }
  }

  @Test(.dependencies, .keyWindow) func escOnTheCloseQuestionOnlyCancels() async throws {
    let answers = LockIsolated<[RemoteKageFileTabClose.Answer]>([])
    let question = CloseQuestion(
      pending: RemoteKageFileTabClose(
        selection: Self.selection, tab: RemoteKageFileTab(id: UUID(1), fileURL: URL(filePath: "/repo/a.txt")),
        discardsUnsavedWork: true),
      answers: answers)
    let hosted = HostedView(question, size: CGSize(width: 600, height: 400))
    defer { hosted.close() }
    try #require(await hosted.eventually { hosted.window.attachedSheet != nil })

    try hosted.press(.escape)

    #expect(await hosted.eventually { hosted.window.attachedSheet == nil })
    #expect(!answers.value.isEmpty)
    #expect(answers.value.allSatisfy { $0 == .cancel }, "answered \(answers.value)")
  }

  /// The close question over the real tabs, beside an open preview: the alert shows
  /// what the reducer asks and answers it.
  @Observable
  fileprivate final class Asking {
    private(set) var pending: RemoteKageFileTabClose?
    @ObservationIgnored let store: StoreOf<RemoteKageFeature>
    @ObservationIgnored let contents: RemoteKageFileContents
    @ObservationIgnored let source = InMemoryFileSystemSource()
    @ObservationIgnored let preview: FilePreview

    nonisolated deinit {}

    init() {
      source.addFile("/repo/a.txt", "a.txt on disk")
      source.addFile("/repo/seen.txt", "seen")
      let source = source
      let contents = RemoteKageFileContents { _, _ in source }
      self.contents = contents
      preview = FilePreview(source: source) { _ in false }
      var state = RemoteKageFeature.State()
      state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
      state.hostStates[Fixtures.hostID] = RemoteKageFeature.HostState(
        status: .online, lastSnapshot: Fixtures.snapshot(tabs: [Fixtures.tab("t1")]))
      store = Store(initialState: state) {
        RemoteKageFeature()
      } withDependencies: {
        $0.uuid = .incrementing
        $0[RemoteKageFileContents.self] = contents
        $0.remoteKageClient.screen = { _, _, _ in "$" }
      }
    }

    func send(_ action: RemoteKageFeature.FileTabAction) {
      store.send(.fileTabs(action))
      pending = store.withState(\.pendingFileTabClose)
    }

    var shownContent: FileViewerContent? { tab.flatMap { contents.content(for: $0.id) } }

    var tab: RemoteKageFileTab? { store.withState { $0.fileTabs[selection]?.tabs.first } }

    func edited() async throws -> FileViewerModel {
      send(.open(selection, URL(filePath: "/repo/a.txt")))
      let model = try #require(tab.flatMap { contents.content(for: $0.id)?.model })
      let isLoaded = await serveEventually(timeout: .seconds(60)) { @MainActor in model.loadState == .loaded }
      try #require(isLoaded)
      model.text = "edited"
      return model
    }

    func close() throws {
      send(.close(selection, try #require(tab?.id)))
    }
  }

  private struct AskingView: View {
    let asking: Asking

    var body: some View {
      Group {
        if let content = asking.shownContent {
          RemoteKageFileTabView(content: content)
        } else {
          Color.clear
        }
      }
      .safeAreaInset(edge: .trailing, spacing: 0) { FilePreviewPane(preview: asking.preview) }
      .modifier(RemoteKageFileTabCloseAlert(pending: asking.pending) { asking.send(.closeAnswered($0)) })
    }
  }

  enum Escapes: CaseIterable {
    case once
    case twice
    case beforeTheQuestionShows
    case whileTheQuestionGoes
    case inTheWindowBehindTheQuestion
  }

  enum Keyboard: CaseIterable {
    case inTheEditor
    case inThePreview
  }

  @Test(.dependencies, .keyWindow, arguments: Escapes.allCases, Keyboard.allCases)
  func escNeverDropsAnEdit(_ escapes: Escapes, with keyboard: Keyboard) async throws {
    let asking = Asking()
    let model = try await asking.edited()
    asking.preview.show(URL(filePath: "/repo/seen.txt"))
    let hosted = HostedView(AskingView(asking: asking), size: CGSize(width: 1200, height: 600))
    defer { hosted.close() }
    func text() -> NSTextView? { hosted.views(NSTextView.self).first { $0.isEditable == (keyboard == .inTheEditor) } }
    #expect(await hosted.eventually { text() != nil })
    hosted.window.makeFirstResponder(text())

    try asking.close()
    #expect(asking.pending?.discardsUnsavedWork == true)
    if escapes == .beforeTheQuestionShows { try hosted.press(.escape) }
    #expect(await hosted.eventually { hosted.window.attachedSheet != nil || asking.pending == nil })
    switch escapes {
    case .once, .beforeTheQuestionShows: try hosted.press(.escape)
    case .inTheWindowBehindTheQuestion:
      hosted.send(
        try [NSEvent.EventType.keyDown, .keyUp].map { try hosted.keyEvent($0, .escape, to: hosted.window) })
      #expect(await hosted.eventually { hosted.window.attachedSheet != nil || asking.pending == nil })
      if asking.pending != nil { try hosted.press(.escape) }
    case .twice:
      try hosted.press(.escape)
      #expect(await hosted.eventually { hosted.window.attachedSheet == nil })
      try hosted.press(.escape)
    case .whileTheQuestionGoes:
      hosted.send(
        try [NSEvent.EventType.keyDown, .keyUp, .keyDown, .keyUp].map { try hosted.keyEvent($0, .escape) })
    }

    #expect(await hosted.eventually { hosted.window.attachedSheet == nil && asking.pending == nil })
    let tab = try #require(asking.tab, "the tab is gone")
    #expect(asking.contents.content(for: tab.id)?.model === model)
    #expect(model.text == "edited")
    #expect(model.isDirty)
    #expect(asking.source.contents(of: "/repo/a.txt") == "a.txt on disk")
    #expect(await model.saved())
    #expect(asking.source.contents(of: "/repo/a.txt") == "edited")
  }

  @Test(.dependencies, .keyWindow) func onlyTheDiscardButtonDropsTheEdit() async throws {
    let asking = Asking()
    let model = try await asking.edited()
    let hosted = HostedView(AskingView(asking: asking), size: CGSize(width: 1200, height: 600))
    defer { hosted.close() }
    try asking.close()
    #expect(await hosted.eventually { hosted.window.attachedSheet?.button("Discard Changes") != nil })

    hosted.window.attachedSheet?.button("Discard Changes")?.performClick(nil)

    #expect(await hosted.eventually { asking.tab == nil })
    #expect(asking.contents.contents.isEmpty)
    #expect(model.text == "edited")
    #expect(asking.source.contents(of: "/repo/a.txt") == "a.txt on disk")
  }

  @Test(.dependencies) func aQuestionAskedOverAnotherAnswersOnlyTheLastOne() async throws {
    let harness = Self.harness()
    let first = try await harness.open("a.txt")
    first.text = "edited a"
    try await harness.open("b.txt").text = "edited b"
    try await harness.close("a.txt")
    try await harness.close("b.txt")
    #expect(harness.store.state.pendingFileTabClose?.tab.name == "b.txt")

    await harness.store.send(.fileTabs(.closeAnswered(.cancel)))
    #expect(harness.tabs().tabs.map(\.name) == ["a.txt", "b.txt"])

    try await harness.close("a.txt")
    try await harness.close("b.txt")
    await harness.store.send(.fileTabs(.closeAnswered(.close)))
    #expect(harness.tabs().tabs.map(\.name) == ["a.txt"])
    #expect(first.text == "edited a")

    await harness.store.send(.fileTabs(.closeAnswered(.close)))
    #expect(harness.tabs().tabs.map(\.name) == ["a.txt"])
    #expect(first.isDirty)
  }

  @Test(.dependencies) func anUnansweredQuestionDropsNothingWhenItsTabIsLeftOrShownAgain() async throws {
    let harness = Self.harness()
    let model = try await harness.open("a.txt")
    model.text = "edited"
    try await harness.close("a.txt")

    await harness.store.send(.select(Self.otherWorktree))
    await harness.store.send(.select(Self.selection))
    await harness.store.send(.fileTabs(.open(Self.selection, URL(filePath: "/repo/a.txt"))))
    await harness.store.send(.fileTabs(.closeAnswered(.cancel)))

    #expect(harness.front == "a.txt")
    #expect(try harness.content("a.txt").model === model)
    #expect(model.text == "edited")
  }

  @Test(.dependencies) func anEditSurvivesWhateverItsHostReports() async throws {
    let harness = Self.harness()
    let model = try await harness.open("a.txt")
    model.text = "edited"
    func isKept() throws -> Bool {
      try harness.content("a.txt").model === model && model.text == "edited" && model.isDirty
    }

    harness.source.modifyExternally("/repo/a.txt", "changed on the host")
    let explorer = FileExplorerModel(
      rootURL: URL(filePath: "/repo", directoryHint: .isDirectory), source: harness.source)
    await explorer.reload()
    #expect(try isKept())

    let gone = Fixtures.snapshot(tabs: [], worktreeID: "/elsewhere")
    let back = Fixtures.snapshot(tabs: [Fixtures.tab("t1"), Fixtures.tab("t2")])
    let reports: [Result<HostSnapshot, RemoteKageError>] = [
      .failure(.unreachable("timeout")), .success(back), .failure(.kageNotRunning), .success(gone), .success(back),
    ]
    for report in reports {
      await harness.store.send(.snapshotResponse(Fixtures.hostID, report))
      #expect(try isKept(), "after \(report)")
    }
    #expect(harness.front == "a.txt")

    var moved = Fixtures.host
    moved.address = "mini-new.example"
    harness.store.state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [moved, Fixtures.otherHost]) }
    await harness.store.send(.hostsFileChanged)
    #expect(try isKept())

    #expect(await !model.saved())
    #expect(model.externalChangePending)
    #expect(try isKept())
    #expect(harness.source.contents(of: "/repo/a.txt") == "changed on the host")
  }

  @Test(.dependencies) func anOpenTabFollowsItsHostToANewAddress() async throws {
    var moved = Fixtures.host
    moved.address = "mini-moved.example"
    let sources = [Fixtures.host.address: InMemoryFileSystemSource(), moved.address: InMemoryFileSystemSource()]
    for source in sources.values { source.addFile("/repo/a.txt", "on disk") }
    let contents = RemoteKageFileContents { host, _ in sources[host.address]! }
    let state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
    let store = TestStore(initialState: state) {
      RemoteKageFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0.continuousClock = ImmediateClock()
      $0[RemoteKageFileContents.self] = contents
      $0.remoteKageClient.snapshot = { _ in Fixtures.snapshot(tabs: []) }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.fileTabs(.open(Self.selection, URL(filePath: "/repo/a.txt"))))
    let model = try #require(contents.contents.values.first?.model)
    let isLoaded = await serveEventually(timeout: .seconds(20)) { @MainActor in model.loadState == .loaded }
    try #require(isLoaded)
    model.text = "edited"

    store.state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [moved]) }
    await store.send(.hostsFileChanged)

    #expect(model.text == "edited")
    #expect(await model.saved())
    #expect(sources[moved.address]?.contents(of: "/repo/a.txt") == "edited")
    #expect(sources[Fixtures.host.address]?.contents(of: "/repo/a.txt") == "on disk")

    sources[moved.address]?.modifyExternally("/repo/a.txt", "changed there")
    await model.reloadFromDisk()
    #expect(model.text == "changed there")
  }

  @Test(.dependencies) func removingAHostNamesTheEditsThatGoWithIt() async throws {
    let harness = Self.harness()
    func message() -> String { harness.store.state.settings.alert?.message.map { String(state: $0) } ?? "" }
    try await harness.open("b.txt")
    await harness.store.send(.settings(.removeButtonTapped(Fixtures.hostID)))
    #expect(message() == "Kage stops showing ahmet@mini.example. Nothing changes on that Mac.")

    try await harness.open("a.txt").text = "edited"
    try await harness.open("c.txt", in: Self.otherMachine).text = "edited elsewhere"
    await harness.store.send(.settings(.removeButtonTapped(Fixtures.hostID)))
    #expect(
      message() == "Kage stops showing ahmet@mini.example. Nothing changes on that Mac. "
        + "Unsaved edits in a.txt are discarded.")
  }

  @Test(.dependencies) func discardingClosesWithoutWriting() async throws {
    let harness = Self.harness()
    try await harness.open("a.txt").text = "edited"
    try await harness.close("a.txt")
    await harness.store.send(.fileTabs(.closeAnswered(.close)))
    #expect(harness.store.state.pendingFileTabClose == nil)
    #expect(harness.tabs().tabs.isEmpty)
    #expect(harness.contents.contents.isEmpty)
    #expect(harness.source.contents(of: "/repo/a.txt") == "a.txt on disk")
  }

  @Test(.dependencies) func saveAndCloseWritesFirst() async throws {
    let harness = Self.harness()
    try await harness.open("a.txt").text = "edited"
    harness.source.holdWrites()
    try await harness.close("a.txt")
    await harness.store.send(.fileTabs(.closeAnswered(.saveAndClose)))
    #expect(harness.tabs().tabs.map(\.name) == ["a.txt"])

    harness.source.releaseWrites()
    await harness.store.receive(\.fileTabs.saveEnded)
    #expect(harness.tabs().tabs.isEmpty)
    #expect(harness.source.contents(of: "/repo/a.txt") == "edited")
  }

  @Test(.dependencies) func aSaveThatFailsKeepsTheTabAndShowsIt() async throws {
    let harness = Self.harness()
    let model = try await harness.open("a.txt")
    model.text = "edited"
    harness.source.setWriteFailure(.connection("Host unreachable"))
    await harness.store.send(.selectTab(Self.selection, tabID: "t2"))
    try await harness.close("a.txt")
    await harness.store.send(.fileTabs(.closeAnswered(.saveAndClose)))
    await harness.store.receive(\.fileTabs.saveEnded)

    #expect(harness.front == "a.txt")
    #expect(try harness.content("a.txt").model === model)
    #expect(model.text == "edited")
    #expect(model.saveErrorMessage == "Host unreachable")
  }

  @Test(.dependencies) func typingWhileTheSaveRunsKeepsTheTab() async throws {
    let harness = Self.harness()
    let model = try await harness.open("a.txt")
    model.text = "edited"
    harness.source.holdWrites()
    try await harness.close("a.txt")
    await harness.store.send(.fileTabs(.closeAnswered(.saveAndClose)))
    let source = harness.source
    #expect(await serveEventually(timeout: .seconds(20)) { source.heldWriteCount == 1 })
    model.text = "edited more"
    harness.source.releaseWrites()
    await harness.store.receive(\.fileTabs.saveEnded)

    #expect(harness.front == "a.txt")
    #expect(model.isDirty)
    #expect(model.text == "edited more")
  }

  @Test(.dependencies) func closingTheFrontTabShowsItsNeighbourThenTheHostsTab() async throws {
    let harness = Self.harness()
    for name in ["a.txt", "b.txt", "c.txt"] { try await harness.open(name) }
    await harness.store.send(.fileTabs(.open(Self.selection, URL(filePath: "/repo/b.txt"))))
    try await harness.close("b.txt")
    #expect(harness.front == "c.txt")
    try await harness.close("c.txt")
    #expect(harness.front == "a.txt")
    try await harness.close("a.txt")
    #expect(harness.front == nil)
    #expect(harness.store.state.shownTab == Fixtures.key("t1"))
  }

  @Test(.dependencies) func closingATabBehindAnotherLeavesTheFrontAlone() async throws {
    let harness = Self.harness()
    for name in ["a.txt", "b.txt"] { try await harness.open(name) }
    try await harness.close("a.txt")
    #expect(harness.front == "b.txt")
    #expect(harness.tabs().tabs.map(\.name) == ["b.txt"])
  }

  @Test(.dependencies) func aRemovedHostTakesItsFileTabsAlong() async throws {
    let harness = Self.harness()
    try await harness.open("a.txt")
    try await harness.open("a.txt", in: Self.otherMachine)
    harness.store.state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.otherHost]) }
    await harness.store.send(.hostsFileChanged)
    #expect(harness.tabs().tabs.isEmpty)
    #expect(harness.tabs(Self.otherMachine).tabs.map(\.name) == ["a.txt"])
    #expect(harness.contents.contents.count == 1)
  }

  @Test(.dependencies) func editsCanBeSavedAfterTheFileChannelWentIdle() async throws {
    let clock = TestClock()
    let launcher = FakeServeLauncher()
    let session = RemoteKageServeSession(launcher: launcher.launcher, clock: clock)
    let source = RemoteFileSystemSource(hostID: Fixtures.hostID, session: session)
    let contents = RemoteKageFileContents { _, _ in source }
    let tab = RemoteKageFileTab(id: UUID(1), fileURL: URL(filePath: "/repo/a.txt"))
    contents.open(tab, on: Fixtures.host, cliPath: nil)
    let model = try #require(contents.content(for: tab.id)?.model)
    let first = try await launcher.channel(0)
    try await first.answerHello()
    let read = try await first.request(.read)
    first.respond(to: read.id, with: RemoteFileReadResult(data: Data("before".utf8), size: 6, mtime: 1_000))
    #expect(await serveEventually(timeout: .seconds(20)) { @MainActor in model.loadState == .loaded })
    model.text = "after"

    await clock.advance(by: .seconds(31))
    #expect(await serveEventually(timeout: .seconds(20)) { first.inputClosed.value })

    let save = Task { await contents.save(tab.id) }
    let second = try await launcher.channel(1)
    try await second.answerHello()
    let write = try await second.request(.write)
    #expect(write.data == Data("after".utf8))
    second.respond(to: write.id, with: RemoteFileWriteResult(mtime: 2_000))
    #expect(await save.value)
    #expect(!model.isDirty)
  }

  @Test func anEditedHostGetsANewPreview() {
    let previews = FilePreviews()
    func source() -> RemoteFileSystemSource {
      RemoteFileSystemSource(
        hostID: Fixtures.hostID,
        session: RemoteKageServeSession(launcher: FakeServeLauncher().launcher, clock: TestClock()))
    }
    let before = source()
    let after = source()
    let first = previews.preview(for: Self.selection, source: before) { _ in }
    #expect(previews.preview(for: Self.selection, source: before) { _ in } === first)
    #expect(previews.preview(for: Self.selection, source: after) { _ in } !== first)
  }

  @Test(.dependencies, .keyWindow) func theEditorKeepsItsTextAndTakesTheKeyboardBackWhenShownAgain() async throws {
    let source = InMemoryFileSystemSource()
    source.addFile("/repo/a.txt", "one")
    let contents = RemoteKageFileContents { _, _ in source }
    let tab = RemoteKageFileTab(id: UUID(1), fileURL: URL(filePath: "/repo/a.txt"))
    contents.open(tab, on: Fixtures.host, cliPath: nil)
    let content = try #require(contents.content(for: tab.id))

    let first = HostedView(RemoteKageFileTabView(content: content), size: CGSize(width: 600, height: 400))
    let editor = try await first.first(NSTextView.self)
    #expect(
      await first.eventually { first.window.firstResponder === editor })
    editor.insertText("x", replacementRange: NSRange(location: 0, length: 0))
    #expect(content.model.isDirty)
    let edited = content.model.text
    first.close()

    let second = HostedView(RemoteKageFileTabView(content: content), size: CGSize(width: 600, height: 400))
    defer { second.close() }
    let shownAgain = try await second.first(NSTextView.self)
    #expect(shownAgain.string == edited)
    #expect(await second.eventually { second.window.firstResponder === shownAgain })
  }

  @Test(.dependencies, .keyWindow) func aRenderedFileTakesTheKeyboardFromTheTerminalBehindIt() async throws {
    let source = InMemoryFileSystemSource()
    source.addFile("/repo/README.md", "# Title")
    let contents = RemoteKageFileContents { _, _ in source }
    let tab = RemoteKageFileTab(id: UUID(1), fileURL: URL(filePath: "/repo/README.md"))
    contents.open(tab, on: Fixtures.host, cliPath: nil)
    let content = try #require(contents.content(for: tab.id))
    let hosted = HostedView(RemoteKageFileTabView(content: content), size: CGSize(width: 600, height: 400))
    defer { hosted.close() }
    let host = try await hosted.first(RemoteKageFileTabHostView.self)
    #expect(
      await hosted.eventually {
        (hosted.window.firstResponder as? NSView)?.isDescendant(of: host) == true
      })
  }
}

extension NSWindow {
  fileprivate func button(_ title: String) -> NSButton? {
    func all(in view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    return all(in: contentView ?? NSView()).lazy.compactMap { $0 as? NSButton }.first { $0.title == title }
  }
}

extension FileViewerModel {
  fileprivate func saved() async -> Bool {
    await save()
    return !isDirty
  }
}
