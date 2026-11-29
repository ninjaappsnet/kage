import ComposableArchitecture
import Foundation
import Testing

@testable import supacode

@MainActor
struct RemoteKageWorktreeDetailTests {
  private let hostID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
  private var host: RemoteKageHost { RemoteKageHost(id: hostID, name: "Mini 1", username: "me", address: "mini1") }

  private func tab(_ id: String, session: String? = "supa-\(UUID().uuidString)", isFocused: Bool = false)
    -> HostSnapshot.Tab
  {
    HostSnapshot.Tab(id: id, title: id, isFocused: isFocused, surfaceID: id, zmxSession: session, agents: [])
  }

  private func snapshot(tabs: [HostSnapshot.Tab] = []) -> HostSnapshot {
    HostSnapshot(
      schemaVersion: 1,
      kageVersion: "1.4.0",
      machineName: "Mac mini",
      zmxPath: "/z/zmx",
      cliPath: "/c",
      workspaces: [],
      repositories: [
        HostSnapshot.Repository(
          id: "/r/app",
          name: "app",
          rootPath: "/r/app",
          workspaceID: nil,
          isGitRepository: true,
          color: nil,
          worktrees: [
            HostSnapshot.Worktree(id: "/r/app", name: "main", path: "/r/app", isMain: true, isPinned: false, tabs: tabs)
          ]
        )
      ]
    )
  }

  // MARK: - File explorer root.

  private func tab(_ id: String, cwd: String?, isFocused: Bool = false) -> HostSnapshot.Tab {
    HostSnapshot.Tab(
      id: id, title: id, isFocused: isFocused, surfaceID: id, zmxSession: nil, agents: [], workingDirectory: cwd)
  }

  @Test func explorerRootIsTheSelectedTabsWorkingDirectory() {
    let tabs = [tab("t1", cwd: "/r/app/a", isFocused: true), tab("t2", cwd: "/r/app/b")]
    #expect(
      RemoteKageWorktreeDetail.explorerRoot(tabs: tabs, selectedTabID: "t2", worktreePath: "/r/app") == "/r/app/b")
  }

  @Test func explorerRootFallsBackToTheWorktreePath() {
    let tabs = [tab("t1", cwd: nil), tab("t2", cwd: "")]
    #expect(RemoteKageWorktreeDetail.explorerRoot(tabs: tabs, selectedTabID: "t1", worktreePath: "/r/app") == "/r/app")
    #expect(RemoteKageWorktreeDetail.explorerRoot(tabs: tabs, selectedTabID: "t2", worktreePath: "/r/app") == "/r/app")
    #expect(RemoteKageWorktreeDetail.explorerRoot(tabs: tabs, selectedTabID: nil, worktreePath: "/r/app") == "/r/app")
    #expect(
      RemoteKageWorktreeDetail.explorerRoot(tabs: tabs, selectedTabID: "gone", worktreePath: "/r/app") == "/r/app")
  }

  // MARK: - Quick answers.

  @Test func quickAnswersMapToTheKeysTheyType() {
    #expect(RemoteKageQuickAnswer.allCases.map(\.title) == ["1", "2", "3", "Esc", "Enter"])
    #expect(RemoteKageQuickAnswer.allCases.map(\.text) == ["1", "2", "3", "\u{1B}", "\r"])
    #expect(RemoteKageQuickAnswer.allCases.allSatisfy { !$0.help.isEmpty })
  }

  // MARK: - Attach availability.

  @Test func attachNeedsBothZmxPathAndSession() {
    let attachable = tab("t1", session: "supa-1")
    #expect(
      RemoteKageAttachAvailability.resolve(zmxPath: "/z/zmx", tab: attachable)
        == .available(zmxPath: "/z/zmx", session: "supa-1")
    )
    guard case .unavailable(let noZmx) = RemoteKageAttachAvailability.resolve(zmxPath: nil, tab: attachable) else {
      Issue.record("Expected unavailable without a zmx path")
      return
    }
    #expect(noZmx.contains("zmx"))
    guard
      case .unavailable(let noSession) = RemoteKageAttachAvailability.resolve(
        zmxPath: "/z/zmx",
        tab: tab("t2", session: nil)
      )
    else {
      Issue.record("Expected unavailable without a session")
      return
    }
    #expect(!noSession.isEmpty)
  }

  // MARK: - Unavailable states.

  @Test func unavailableReasonFollowsHostStatus() throws {
    let snap = snapshot()
    let worktree = try #require(snap.repositories.first?.worktrees.first)
    #expect(RemoteKageWorktreeDetail.unavailable(host: nil, hostState: nil, worktree: nil) == .hostRemoved)
    #expect(RemoteKageWorktreeDetail.unavailable(host: host, hostState: nil, worktree: nil) == .connecting)
    #expect(
      RemoteKageWorktreeDetail.unavailable(
        host: host,
        hostState: .init(status: .connecting, lastSnapshot: snap),
        worktree: worktree
      ) == nil
    )
    #expect(
      RemoteKageWorktreeDetail.unavailable(
        host: host,
        hostState: .init(status: .offline("timeout"), lastSnapshot: snap),
        worktree: worktree
      ) == .offline("timeout")
    )
    #expect(
      RemoteKageWorktreeDetail.unavailable(host: host, hostState: .init(status: .kageNotRunning), worktree: nil)
        == .kageNotRunning
    )
    #expect(
      RemoteKageWorktreeDetail.unavailable(host: host, hostState: .init(status: .needsUpdate), worktree: nil)
        == .needsUpdate
    )
    #expect(
      RemoteKageWorktreeDetail.unavailable(
        host: host,
        hostState: .init(status: .online, lastSnapshot: snap),
        worktree: nil
      ) == .worktreeMissing
    )
    #expect(
      RemoteKageWorktreeDetail.unavailable(
        host: host,
        hostState: .init(status: .online, lastSnapshot: snap),
        worktree: worktree
      ) == nil
    )
  }

  @Test func everyUnavailableReasonHasCopy() {
    let reasons: [RemoteKageWorktreeDetail.Unavailable] = [
      .hostRemoved, .connecting, .offline("timeout"), .kageNotRunning, .needsUpdate, .worktreeMissing,
    ]
    #expect(reasons.allSatisfy { !$0.title.isEmpty && !$0.message.isEmpty && !$0.systemImage.isEmpty })
    #expect(RemoteKageWorktreeDetail.Unavailable.offline("timeout").message.contains("timeout"))
  }

  // MARK: - Tab choice.

  @Test func shownTabIsTheStoredOneWhileItExistsThenTheFocusedThenTheFirst() {
    let tabs = [tab("t1"), tab("t2", isFocused: true), tab("t3")]
    #expect(RemoteKageWorktreeDetail.selectedTabID(in: tabs, stored: "t3") == "t3")
    #expect(RemoteKageWorktreeDetail.selectedTabID(in: tabs, stored: "gone") == "t2")
    #expect(RemoteKageWorktreeDetail.selectedTabID(in: tabs, stored: nil) == "t2")
    #expect(RemoteKageWorktreeDetail.selectedTabID(in: [tab("t1"), tab("t3")], stored: nil) == "t1")
    #expect(RemoteKageWorktreeDetail.selectedTabID(in: [], stored: "t1") == nil)
  }

  // MARK: - Mounted terminals.

  @Test func everyAttachedTabOfTheWorktreeStaysMountedInStripOrder() {
    let tabs = [tab("t1", session: "s1"), tab("t2", session: "s2"), tab("t3", session: nil), tab("t4", session: "s4")]
    let otherHost = UUID()
    let attached: Set<RemoteKageTabKey> = [
      .init(hostID: hostID, tabID: "t4"),
      .init(hostID: hostID, tabID: "t1"),
      .init(hostID: hostID, tabID: "t3"),
      .init(hostID: otherHost, tabID: "t2"),
    ]

    let mounted = RemoteKageWorktreeDetail.mountedTerminals(
      hostID: hostID,
      tabs: tabs,
      attachedTabs: attached,
      zmxPath: "/z/zmx"
    )

    #expect(mounted.map(\.key.tabID) == ["t1", "t4"])
    #expect(mounted.map(\.session) == ["s1", "s4"])
    #expect(mounted.allSatisfy { $0.zmxPath == "/z/zmx" })
    #expect(
      RemoteKageWorktreeDetail.mountedTerminals(hostID: hostID, tabs: tabs, attachedTabs: attached, zmxPath: nil)
        .isEmpty
    )
  }

  // MARK: - Toolbar title, same layout as a local worktree.

  @Test func toolbarTitleShowsTheWorktreeOverItsProjectAndHost() throws {
    let title = RemoteKageWorktreeDetail.toolbarTitle(hostName: "Mini 1", snapshot: snapshot(), worktreeID: "/r/app")

    guard case .git(let payload) = try #require(title) else {
      Issue.record("Expected a git title, got \(String(describing: title))")
      return
    }
    #expect(payload.displayTitle == "main")
    #expect(payload.branchName == "main")
    #expect(payload.repositoryName == "app")
    #expect(payload.hostInfo == "Mini 1")
    // The host shows as visible text after the remote glyph ("app 📶 · Mini 1"),
    // in the neutral trail color rather than the main-worktree yellow.
    #expect(payload.worktreeSubtitle == "Mini 1")
    #expect(payload.accent == .default)
    #expect(payload.rootURL == URL(filePath: "/r/app"))
  }

  @Test func toolbarTitleForAFolderProjectIsTheFolderName() {
    var snapshot = snapshot()
    snapshot.repositories[0].isGitRepository = false
    snapshot.repositories[0].name = "notes"

    let title = RemoteKageWorktreeDetail.toolbarTitle(hostName: "Mini 1", snapshot: snapshot, worktreeID: "/r/app")

    #expect(title == .folder(name: "notes · Mini 1", tint: nil, hostInfo: "Mini 1"))
  }

  @Test func toolbarAccessibilityLabelNamesTheHostAsAHostNotAWorktree() {
    #expect(
      RemoteKageWorktreeDetail.toolbarAccessibilityLabel(
        hostName: "Mini 1", snapshot: snapshot(), worktreeID: "/r/app") == "Branch main in app on Mini 1")
    var folder = snapshot()
    folder.repositories[0].isGitRepository = false
    #expect(
      RemoteKageWorktreeDetail.toolbarAccessibilityLabel(hostName: "Mini 1", snapshot: folder, worktreeID: "/r/app")
        == "Folder app on Mini 1")
    #expect(
      RemoteKageWorktreeDetail.toolbarAccessibilityLabel(hostName: "Mini 1", snapshot: nil, worktreeID: "/r/app")
        == "Mini 1")
  }

  @Test func toolbarTitleIsNilWhileTheWorktreeIsUnknown() {
    #expect(RemoteKageWorktreeDetail.toolbarTitle(hostName: "Mini 1", snapshot: nil, worktreeID: "/r/app") == nil)
    #expect(
      RemoteKageWorktreeDetail.toolbarTitle(hostName: "Mini 1", snapshot: snapshot(), worktreeID: "/r/gone") == nil)
  }

  // MARK: - Seen by viewing.

  @Test func aShownTabIsReadOnlyWhileSomeoneCanSeeIt() {
    let seen = WindowActivityState(isKeyWindow: true, isVisible: true)
    #expect(
      RemoteKageWorktreeDetail.tabToMarkRead(tabID: "t1", unreadIDs: ["n1"], activity: seen, isAppActive: true)
        == "t1")
    // A window parked in the background must not clear the host's bell.
    #expect(
      RemoteKageWorktreeDetail.tabToMarkRead(tabID: "t1", unreadIDs: ["n1"], activity: seen, isAppActive: false)
        == nil)
    #expect(
      RemoteKageWorktreeDetail.tabToMarkRead(
        tabID: "t1", unreadIDs: ["n1"], activity: WindowActivityState(isKeyWindow: false, isVisible: true),
        isAppActive: true) == nil)
    #expect(
      RemoteKageWorktreeDetail.tabToMarkRead(
        tabID: "t1", unreadIDs: ["n1"], activity: WindowActivityState(isKeyWindow: true, isVisible: false),
        isAppActive: true) == nil)
    #expect(
      RemoteKageWorktreeDetail.tabToMarkRead(tabID: "t1", unreadIDs: [], activity: seen, isAppActive: true) == nil)
    #expect(
      RemoteKageWorktreeDetail.tabToMarkRead(tabID: nil, unreadIDs: ["n1"], activity: seen, isAppActive: true) == nil)
  }
}
