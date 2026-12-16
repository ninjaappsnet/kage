import AppKit
import Clocks
import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import SupacodeSettingsShared
import SwiftUI
import Testing

@testable import supacode

/// The remote worktree's own view, over a stand-in host.
extension RemoteFileTabsTests {
  private typealias Fixtures = RemoteKagePollingFixtures

  private static let selection = Fixtures.selection
  private static let terminalCommand = RemoteKageAttachedSurface.Configuration(
    command: "/bin/sleep 600", workingDirectory: URL(filePath: "/tmp"), environment: [:], commandWrapper: [],
    disableShellIntegration: true)

  @MainActor
  private final class Detail {
    let store: StoreOf<RemoteKageFeature>
    let contents: RemoteKageFileContents
    let hosted: HostedView
    private let serving: Task<Void, Never>

    nonisolated deinit {}

    init(hostTabs: [String] = ["t1", "t2"], attached: Set<String> = [], showsExplorer: Bool = false) {
      @Shared(.appStorage("fileExplorerVisible")) var isExplorerVisible = false
      $isExplorerVisible.withLock { $0 = showsExplorer }
      let files = InMemoryFileSystemSource()
      files.addFile("\(Fixtures.worktreeID)/a.txt", "a on the host")
      files.addFile("\(Fixtures.worktreeID)/README.md", "# Title")
      let host = FakeServeLauncher()
      serving = Task { await host.serve(files) }
      let contents = RemoteKageFileContents { _, _ in files }
      self.contents = contents
      var state = RemoteKageFeature.State()
      state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [Fixtures.host]) }
      state.hostStates[Fixtures.hostID] = RemoteKageFeature.HostState(
        status: .online, lastSnapshot: Fixtures.snapshot(tabs: hostTabs.map { Fixtures.tab($0) }))
      state.selection = selection
      state.attachedTabs = Set(attached.map { Fixtures.key($0) })
      store = HostableStore.make(state, RemoteKageFeature()) {
        $0.uuid = .incrementing
        $0[RemoteKageFileContents.self] = contents
        $0.remoteKageClient.screen = { _, _, _ in "$" }
      }
      let services = RemoteKageWorktreeServices(
        sessions: RemoteKageFileSessions(clock: TestClock(), environment: [:]) { _, _ in host.launcher },
        previews: FilePreviews(), contents: contents,
        attachConfiguration: { _, _, _ in .success(terminalCommand) })
      hosted = HostedView(
        RemoteKageWorktreeView(store: store, selection: selection, services: services)
          .environment(\.remoteKageGhosttyRuntime, GhosttyRuntime()),
        size: CGSize(width: 1400, height: 600))
    }

    func close() {
      hosted.close()
      serving.cancel()
    }

    var tabs: RemoteKageFileTabs { store.withState { $0.fileTabs[selection] ?? RemoteKageFileTabs() } }

    func send(_ action: RemoteKageFeature.FileTabAction) {
      store.send(.fileTabs(action))
      hosted.layout()
    }

    @discardableResult
    func open(_ name: String) async throws -> FileViewerModel {
      send(.open(selection, URL(filePath: "\(Fixtures.worktreeID)/\(name)")))
      let model = try #require(tabs.front.flatMap { contents.content(for: $0.id)?.model })
      #expect(await hosted.eventually { model.loadState == .loaded })
      let file = try await hosted.first(RemoteKageFileTabHostView.self)
      #expect(await hosted.eventually { self.hosted.hasKeyboard(inside: file) })
      return model
    }

    func text(_ string: String) -> NSTextView? {
      hosted.views(NSTextView.self).first { $0.string == string }
    }

    func clickExplorerRow(_ name: String, count: Int = 1) throws {
      let row = try #require(["README.md": 1, "a.txt": 0][name])
      try hosted.click(at: CGPoint(x: 120, y: 53 + CGFloat(row) * 21), count: count)
    }
  }

  @Test(.dependencies, .keyWindow) func aClickInTheExplorerPreviewsRightOfTheHostsTab() async throws {
    let detail = Detail(showsExplorer: true)
    defer { detail.close() }
    await detail.hosted.settle()

    #expect(
      await detail.hosted.eventually {
        if detail.text("a on the host") == nil { try? detail.clickExplorerRow("a.txt") }
        return detail.text("a on the host") != nil
      })

    let text = try #require(detail.text("a on the host"))
    #expect(!text.isEditable)
    #expect(text.convert(text.bounds, to: nil).minX > 700)
    #expect(detail.tabs.tabs.isEmpty)
  }

  @Test(.dependencies, .keyWindow) func aDoubleClickInTheExplorerOpensATabThatItsStripShows() async throws {
    let detail = Detail(hostTabs: [], showsExplorer: true)
    defer { detail.close() }
    #expect(
      await detail.hosted.eventually {
        if detail.text("a on the host") == nil { try? detail.clickExplorerRow("a.txt") }
        return detail.text("a on the host") != nil
      })

    try detail.clickExplorerRow("a.txt", count: 2)

    #expect(await detail.hosted.eventually { detail.tabs.tabs.map(\.name) == ["a.txt"] })
    #expect(await detail.hosted.eventually { detail.text("a on the host")?.isEditable == true })
  }

  @Test(.dependencies, .keyWindow) func aClickOnAFilesTabInTheStripShowsIt() async throws {
    let detail = Detail(hostTabs: [])
    defer { detail.close() }
    try await detail.open("a.txt")
    try await detail.open("README.md")
    #expect(detail.tabs.front?.name == "README.md")

    try detail.hosted.click(at: CGPoint(x: 40, y: 12))

    #expect(await detail.hosted.eventually { detail.tabs.front?.name == "a.txt" })
  }

  @Test(.dependencies, .keyWindow) func anAttachedTerminalRunsOnBehindAFile() async throws {
    let detail = Detail(attached: ["t1"])
    defer { detail.close() }
    let terminal = try await detail.hosted.first(GhosttySurfaceView.self)

    try await detail.open("a.txt")
    await detail.hosted.settle()

    #expect(detail.hosted.views(GhosttySurfaceView.self) == [terminal])
    #expect(terminal.surface != nil)
  }

  @Test(.dependencies, .keyWindow) func closingATabWithEditsAsksInTheWorktreesWindow() async throws {
    let detail = Detail()
    defer { detail.close() }
    try await detail.open("a.txt").text = "edited"
    #expect(detail.hosted.window.attachedSheet == nil)

    detail.send(.close(Self.selection, try #require(detail.tabs.front?.id)))

    #expect(await detail.hosted.eventually { detail.hosted.window.attachedSheet != nil })
    try detail.hosted.press(.escape)
    #expect(await detail.hosted.eventually { detail.hosted.window.attachedSheet == nil })
    #expect(detail.tabs.front?.name == "a.txt")
  }

  @Test(.dependencies, .keyWindow, arguments: ["README.md", "a.txt"])
  func aTerminalThatArrivesBehindAFileLeavesItTheKeyboard(_ name: String) async throws {
    let detail = Detail()
    defer { detail.close() }
    try await detail.open(name)
    let file = try await detail.hosted.first(RemoteKageFileTabHostView.self)

    detail.store.send(.attachTab(Fixtures.key("t1")))
    let terminal = try await detail.hosted.first(GhosttySurfaceView.self)
    await detail.hosted.settle()

    #expect(
      detail.hosted.hasKeyboard(inside: file),
      "it went to \(String(describing: detail.hosted.window.firstResponder))")

    detail.send(.close(Self.selection, try #require(detail.tabs.front?.id)))
    #expect(await detail.hosted.eventually { detail.hosted.window.firstResponder === terminal })
  }

  @Test(.dependencies, .keyWindow) func aTerminalThatArrivesBehindAFileLeavesTheExplorerTheKeyboard() async throws {
    let detail = Detail(showsExplorer: true)
    defer { detail.close() }
    try await detail.open("README.md")
    let file = try await detail.hosted.first(RemoteKageFileTabHostView.self)
    #expect(
      await detail.hosted.eventually {
        if detail.hosted.hasKeyboard(inside: file) { try? detail.clickExplorerRow("a.txt") }
        return detail.text("a on the host") != nil && !detail.hosted.hasKeyboard(inside: file)
      })
    await detail.hosted.settle()
    let explorer = detail.hosted.window.firstResponder

    detail.store.send(.attachTab(Fixtures.key("t1")))
    let terminal = try await detail.hosted.first(GhosttySurfaceView.self)
    await detail.hosted.settle()

    #expect(detail.hosted.window.firstResponder !== terminal)
    #expect(detail.hosted.window.firstResponder === explorer)
  }

  @Test(arguments: [true, false]) func aTerminalNeverTakesTheKeyboardFromAFileInFront(firstShow: Bool) {
    let window = NSWindow()
    window.isReleasedWhenClosed = false
    let file = RemoteKageFileTabHostView(
      content: FileViewerContent(id: ContentID(rawValue: UUID(1)), fileURL: URL(filePath: "/repo/README.md")))
    let inside = NSView()
    file.addSubview(inside)
    window.contentView = file

    for responder in [file, inside] {
      let owner = RemoteKageSurfaceFocus.owner(of: responder, in: window)
      #expect(!RemoteKageSurfaceFocus.shouldClaim(firstShow: firstShow, currentOwner: owner))
    }
  }
}

extension FakeServeLauncher {
  /// Answers every request on every channel from `files`, until cancelled.
  @MainActor fileprivate func serve(_ files: InMemoryFileSystemSource) async {
    var answered: [Int] = []
    while !Task.isCancelled {
      for (index, channel) in channels.value.enumerated() {
        if answered.count == index { answered.append(0) }
        let requests = channel.requests.value.dropFirst(answered[index])
        answered[index] += requests.count
        for request in requests { await channel.answer(request, from: files) }
      }
      await HostedView.nextRunLoopTurn()
    }
  }
}

extension FakeServeChannel {
  fileprivate func answer(_ request: RemoteFileRequest, from files: InMemoryFileSystemSource) async {
    func milliseconds(_ date: Date?) -> Int64 { Int64((date?.timeIntervalSince1970 ?? 0) * 1_000) }
    func wire(_ kind: FileSystemEntry.Kind) -> RemoteFileKind { kind == .directory ? .dir : .file }
    let url = URL(filePath: request.path ?? "/")
    do {
      switch request.operation {
      case .hello:
        respond(
          to: request.id,
          with: RemoteFileHelloResult(protocolVersion: RemoteFileWire.protocolVersion, kageVersion: "9.9.9"))
      case .list:
        let entries = try files.list(url, showsHiddenFiles: request.showHidden == true)
        respond(
          to: request.id,
          with: RemoteFileListResult(
            entries: entries.map {
              .init(
                name: $0.name, kind: wire($0.kind), size: Int64($0.size ?? 0), mtime: milliseconds($0.modificationDate))
            }))
      case .stat:
        let info = try files.stat(url)
        respond(
          to: request.id,
          with: RemoteFileStatResult(
            kind: wire(info.kind), size: Int64(info.size), mtime: milliseconds(info.modificationDate)))
      case .read:
        let file = try await files.read(url, maxBytes: Int(request.maxBytes ?? 0))
        respond(
          to: request.id,
          with: RemoteFileReadResult(
            data: file.data, size: Int64(file.size), mtime: milliseconds(file.modificationDate)))
      case .gitStatus:
        fail(request.id, RemoteFileError(code: .notGit, message: "Not a git repository"))
      case .watch:
        respond(to: request.id, with: RemoteFileEmptyResult())
      case .write:
        fail(request.id, RemoteFileError(code: .permission, message: "Not here"))
      }
    } catch {
      fail(request.id, RemoteFileError(code: .notFound, message: error.localizedDescription))
    }
  }
}
