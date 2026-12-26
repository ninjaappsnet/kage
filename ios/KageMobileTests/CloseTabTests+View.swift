import ComposableArchitecture
import Testing
import UIKit

@testable import KageMobileKit

extension CloseTabTests {
  @Test(.timeLimit(.minutes(1)))
  func theSessionOfAListedTabHasAMenuForTheTab() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects())
    app.open(MacSnapshot.firstTab)
    #expect(await reader.finds("Tab Options") != nil, "\(reader.labels)")
    app.send(.projects(.tabOpened(ProjectsFeature.OpenTab(mac: app.paired.id, tab: "no-such-tab"))))
    #expect(await app.window.becomes { reader.element("Tab Options") == nil }, "\(reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func closeTabInTheSessionMenuAsksFirstAndSendsTheRequestOnlyOnceConfirmed() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects())
    app.open(MacSnapshot.firstTab)
    _ = try #require(await reader.finds("Tab Options"), "\(reader.labels)")
    let item = try #require(await reader.barMenuItem("Close Tab", inMenuOf: "Tab Options"))
    item.performWithSender(nil, target: nil)
    #expect(await app.window.becomes { app.state.projects.alert != nil })
    #expect(app.state.projects.alert.map { String(state: $0.title) }?.hasPrefix("Close ") == true)
    #expect(app.state.projects.typing.waiting == nil && app.state.projects.typing.running.isEmpty)
    let tab = ProjectsFeature.OpenTab(mac: app.paired.id, tab: MacSnapshot.firstTab)
    app.send(.projects(.alert(.presented(.closeTabConfirmed(tab)))))
    #expect(
      await app.window.becomes {
        app.state.projects.typing.waiting != nil || !app.state.projects.typing.running.isEmpty
      })
    let action = app.state.projects.typing.waiting ?? app.state.projects.typing.running.first
    guard case .closeTab(let worktree, let id)? = action?.request else {
      Issue.record("asked for \(String(describing: action?.request))")
      return
    }
    #expect(worktree == "/app")
    #expect(id.uuidString == MacSnapshot.firstTab)
  }

  @Test(.timeLimit(.minutes(1)))
  func eachTabRowOffersCloseTabAsAContextMenuAndASwipeAction() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects())
    try await app.openPage()
    _ = try #require(await reader.finds("zsh"))
    let actions = await reader.customActions(of: "zsh")
    #expect(actions.contains("Close Tab"), "\(actions) \(reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func theCloseTabActionOfARowAsksFirstAndSendsNothingUntilConfirmed() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects())
    try await app.openPage()
    #expect(await reader.performCustomAction("Close Tab", of: "zsh"))
    #expect(await app.window.becomes { app.state.projects.alert != nil })
    #expect(app.state.projects.alert.map { String(state: $0.title) } == "Close zsh?")
    #expect(app.state.projects.tabs.pending.isEmpty)
    #expect(app.state.projects.typing.waiting == nil && app.state.projects.typing.running.isEmpty)
    app.send(.projects(.alert(.dismiss)))
    #expect(app.state.projects.tabs.pending.isEmpty)
    #expect(app.state.projects.typing.waiting == nil && app.state.projects.typing.running.isEmpty)
  }
}
