import ComposableArchitecture
import Testing
import UIKit

@testable import KageMobileKit

extension NewTabTests {
  @Test(.timeLimit(.minutes(1)))
  func theNewTabMenuOfAWorktreeOffersShellClaudeAndEachAccountFromTwo() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: MacSnapshot.studio().with(accounts: Self.accounts)))
    try await app.openPage()
    let titles = await reader.menuTitles(inMenuOf: "New Tab in main")
    #expect(titles == ["Shell", "Claude", "Claude as Work", "Claude as Personal"])
  }

  @Test(.timeLimit(.minutes(1)))
  func theNewTabMenuOffersOnlyShellAndClaudeFromOneAccount() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: MacSnapshot.studio().with(accounts: [MacSnapshot.work])))
    try await app.openPage()
    #expect(await reader.menuTitles(inMenuOf: "New Tab in main") == ["Shell", "Claude"])
  }

  @Test(.timeLimit(.minutes(1)))
  func choosingAnItemOfTheMenuAsksForThatKindOfTabInThatWorktree() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: MacSnapshot.studio().with(accounts: Self.accounts)))
    try await app.openPage()
    let item = try #require(await reader.menuItem("Claude as Personal", inMenuOf: "New Tab in main"))
    item.performWithSender(nil, target: nil)
    #expect(
      await app.window.becomes {
        app.state.projects.typing.waiting != nil || !app.state.projects.typing.running.isEmpty
      })
    let action = app.state.projects.typing.waiting ?? app.state.projects.typing.running.first
    guard case .newTab(let worktree, _, let kind)? = action?.request else {
      Issue.record("asked for \(String(describing: action?.request))")
      return
    }
    #expect(worktree == "/app")
    #expect(kind == .claudeAccount("personal"))
    #expect(action?.mac == app.paired.id)
  }

  @Test(.timeLimit(.minutes(1)))
  func choosingShellInTheMenuOfTheSecondWorktreeAsksForATabInThatWorktree() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: MacSnapshot.studio().adding(worktree: "/app-feature", name: "feature")))
    try await app.openPage()
    let item = try #require(await reader.menuItem("Shell", inMenuOf: "New Tab in feature"))
    item.performWithSender(nil, target: nil)
    #expect(
      await app.window.becomes {
        app.state.projects.typing.waiting != nil || !app.state.projects.typing.running.isEmpty
      })
    let action = app.state.projects.typing.waiting ?? app.state.projects.typing.running.first
    guard case .newTab(let worktree, _, .shell)? = action?.request else {
      Issue.record("asked for \(String(describing: action?.request))")
      return
    }
    #expect(worktree == "/app-feature")
  }
}
