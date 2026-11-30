import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct WorktreeTerminalManagerForkCommandTests {
  @Test(.dependencies) func restartTabCommandSwapsTheTabsContent() async {
    let worktree = Worktree(
      id: WorktreeID("/tmp/repo/wt-restart"),
      name: "wt-restart",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo/wt-restart"),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo")
    )
    let manager = withDependencies {
      $0.settingsFileStorage = .inMemory()
      $0.defaultAppStorage = .inMemory
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime())
    }
    let store = Store(
      initialState: AppFeature.State(
        repositories: RepositoriesFeature.State(),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.contentRuntime = ContentRuntime()
      $0[LayoutContentFactory.self] = LayoutContentFactory { request in
        InertTabContent(id: request.contentID, state: request.content)
      }
      $0[ContentSessionKiller.self] = ContentSessionKiller(kill: { _, _ in })
    }
    manager.appStore = store
    var events = manager.eventStream().makeAsyncIterator()
    let id = UUID()
    let tabID = TabID(rawValue: id)
    manager.handleCommand(.createTab(worktree, runSetupScriptIfNew: false, id: id, focusing: false))
    while let event = await events.next() {
      if case .surfaceCreated = event { break }
    }

    manager.handleCommand(.restartTab(worktree, tabID: tabID, resume: nil, focus: false))

    let content = store.withState {
      $0.terminals.layouts[id: worktree.id]?.layout.pane(containingTab: tabID)?.tabs[id: tabID]?.content.id
    }
    #expect(content != nil)
    #expect(content?.rawValue != id)
  }
}
