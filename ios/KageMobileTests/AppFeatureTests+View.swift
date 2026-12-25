import ComposableArchitecture
import Testing
import UIKit

@testable import KageMobileKit

extension AppFeatureTests {
  @Test(.timeLimit(.minutes(1)))
  func theAppsWindowConnectsOnScreenStaysConnectedWhileInactiveAndClosesInTheBackground() async throws {
    let app = try AppWithMac(phase: .active)
    #expect(await app.connects(), "the app was on screen from the start")
    app.enter(.inactive)
    #expect(await app.window.becomes(within: 0.5) { app.mac.isToldToClose } == false)
    app.enter(.background)
    #expect(await app.window.becomes { app.mac.isToldToClose }, "the connection stays open in the background")
    app.mac.end()
    #expect(await app.window.becomes { app.connection?.isLinkOpen == false })
    #expect(app.mac.attempts == 1)
    app.enter(.active)
    #expect(await app.window.becomes { app.mac.attempts == 2 }, "coming back connects again")
    #expect(app.mac.problems.isEmpty)
  }

  @Test(.timeLimit(.minutes(1)))
  func aTabWhoseAgentWaitsForTheUserIsMarkedInTheList() async throws {
    var snapshot = MacSnapshot.studio()
    snapshot.repositories[0].worktrees[0].tabs[0].agents = [.init(kind: "claude", activity: .busy)]
    snapshot.repositories[0].worktrees[0].tabs[1].agents = [.init(kind: "codex", activity: .awaitingInput)]
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: snapshot))
    let mark = try #require(await reader.finds("Waiting for you"))
    let waiting = try #require(reader.element("zsh"))
    let other = try #require(reader.element("claude"))
    #expect(reader.labels.filter { $0 == "Waiting for you" }.count == 1)
    #expect(waiting.accessibilityFrame.maxY < other.accessibilityFrame.minY)
    #expect(mark.accessibilityFrame.maxX < waiting.accessibilityFrame.minX)
    #expect(mark.accessibilityFrame.maxY < other.accessibilityFrame.minY)
    #expect(mark.accessibilityFrame.height > 8)
  }

  @Test(.timeLimit(.minutes(1)))
  func aSessionNamesItsAgentsUnlessItIsClaudeAlone() async throws {
    var snapshot = MacSnapshot.studio()
    snapshot.repositories[0].worktrees[0].tabs[0].agents = [
      .init(kind: "claude", activity: .busy), .init(kind: "codex", activity: .idle),
    ]
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: snapshot))
    let agents = try #require(await reader.finds("Claude Code, Codex"), "\(reader.labels)")
    let title = try #require(reader.element("claude"))
    #expect(reader.element("Working") != nil, "\(reader.labels)")
    #expect(reader.element("zsh") == nil, "a tab without an agent is listed")
    #expect(agents.accessibilityFrame.minY >= title.accessibilityFrame.maxY)
    #expect(agents.accessibilityFrame.height > 8)
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacWhoseConnectionStoppedSaysWhy() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.window.becomes { app.mac.stage == .opening })
    app.mac.refuse(KageSSHError.notAccepted)
    let reason = await reader.finds(
      "This Mac no longer accepts this device. If it was removed there, forget this Mac and pair again.")
    let shown = try #require(reason, "nothing says why the connection stopped")
    let tryAgain = try #require(await reader.finds("Try Again"))
    #expect(shown.accessibilityFrame.height > 8)
    #expect(shown.accessibilityFrame.maxY <= tryAgain.accessibilityFrame.minY)
  }

  @Test(.timeLimit(.minutes(1)))
  func theMenuBesideAMacForgetsIt() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects())
    let item = await reader.menuItem("Forget This Mac", inMenuOf: "Options for Studio")
    let forget = try #require(item, "the menu offers no way to forget the Mac")
    forget.performWithSender(nil, target: nil)
    #expect(app.state.projects.alert?.title == TextState("Forget Studio?"))
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacThatRefusesThisDeviceOffersToTryAgainAndToForgetIt() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.window.becomes { app.mac.stage == .opening })
    app.mac.refuse(KageSSHError.notAccepted)
    let tryAgain = try #require(await reader.finds("Try Again"))
    #expect(tryAgain.accessibilityActivate())
    #expect(await app.window.becomes { app.mac.attempts == 2 && app.mac.stage == .opening })
    app.mac.refuse(KageSSHError.notAccepted)
    let forget = try #require(await reader.finds("Forget This Mac"), "a refused Mac can't be forgotten here")
    #expect(forget.accessibilityActivate())
    #expect(await app.window.becomes { app.state.projects.alert?.title == TextState("Forget Studio?") })
    #expect(await reader.finds("Forget Studio?") != nil)
  }
}
