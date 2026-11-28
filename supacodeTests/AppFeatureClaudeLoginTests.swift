import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct AppFeatureClaudeLoginTests {
  @Test(.dependencies) func logInAgainFromTheUsagePanelOpensClaudeAccountsSettings() async {
    let store = TestStore(initialState: AppFeature.State()) {
      AppFeature()
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.claudeAccounts(.delegate(.openSettings)))
    await store.receive(\.settings.setSelection)
    #expect(store.state.settings.selection == .claudeAccounts)
  }
}
