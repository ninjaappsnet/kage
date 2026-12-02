import ComposableArchitecture
import Foundation
import Sharing
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct MenuBarUnreadOnActiveRowTests {
  @Test func theNotificationFlagAloneRefreshesTheMenuBarWhenTheRowWasAlreadyActive() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      var state = ActiveProjectsFixture.state([ActiveProjectsFixture.repository("alpha", branches: ["x"])])
      let row = WorktreeID("/tmp/alpha/x")
      state.sidebarItems[id: row]?.agentSnapshot.agents = [.init(agent: .claude, activity: .busy)]
      state.applyPostReduceCacheRecomputes(.allSidebar)
      #expect(!state.menuBarSectionsCache.hasUnread)

      let unread = WorktreeTerminalNotification(
        surfaceID: UUID(), title: "claude", body: "done", createdAt: .distantPast, isRead: false)
      state.sidebarItems[id: row]?.notifications = IdentifiedArrayOf(uniqueElements: [unread])
      state.sidebarItems[id: row]?.hasUnseenNotifications = true
      state.applyPostReduceCacheRecomputes(.toolbarNotificationGroups)

      #expect(state.menuBarSectionsCache.hasUnread)
    }
  }
}
