import ComposableArchitecture
import Testing
import UIKit

@testable import KageMobileKit

extension StartTabTests {
  @Test(.timeLimit(.minutes(1)))
  func theSessionViewOffersStartWhereItSaidTheTabHasNoRunningSessionAndTappingItAsksToStart() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: Self.notRunning))
    app.open(MacSnapshot.firstTab)
    #expect(await reader.finds("This tab has no running session on the Mac.") != nil, "\(reader.labels)")
    let start = try #require(await reader.finds("Start Tab"), "\(reader.labels)")
    #expect(app.state.projects.typing.waiting == nil)
    #expect(start.accessibilityActivate())
    #expect(
      await app.window.becomes {
        app.state.projects.typing.waiting != nil || !app.state.projects.typing.running.isEmpty
      })
    let action = app.state.projects.typing.waiting ?? app.state.projects.typing.running.first
    #expect(action?.request == Self.startRequest)
    #expect(await reader.finds("Starting on Studio…") != nil, "\(reader.labels)")
    #expect(reader.element("Start Tab") == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func aFailedStartShowsItsReasonAndARetryButton() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: Self.notRunning))
    app.open(MacSnapshot.firstTab)
    app.send(.projects(.tabs(.startTapped(ProjectsFeature.OpenTab(mac: app.paired.id, tab: MacSnapshot.firstTab)))))
    let id = try #require(app.state.projects.tabs.pending.keys.first)
    app.send(.projects(.typing(.delegate(.actionAnswered(id, .success(.failed("The tab's session didn't start.")))))))
    #expect(await reader.finds("The tab's session didn't start.") != nil, "\(reader.labels)")
    #expect(await reader.finds("Retry") != nil)
    #expect(await reader.finds("Couldn't Start This Tab") != nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func tappingRetryAfterAFailedStartAsksTheMacAgain() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    #expect(await app.connects(answering: Self.notRunning))
    app.open(MacSnapshot.firstTab)
    let tab = ProjectsFeature.OpenTab(mac: app.paired.id, tab: MacSnapshot.firstTab)
    app.send(.projects(.tabs(.startTapped(tab))))
    let first = try #require(app.state.projects.tabs.pending.keys.first)
    app.send(
      .projects(.typing(.delegate(.actionAnswered(first, .success(.failed("The tab's session didn't start.")))))))
    let retry = try #require(await reader.finds("Retry"), "\(reader.labels)")
    #expect(app.state.projects.tabs.pending.isEmpty)
    let failure = TabsState.Start(phase: .failed("The tab's session didn't start."))
    #expect(app.state.projects.tabs.starts[tab] == failure)
    #expect(retry.accessibilityActivate())
    #expect(await app.window.becomes { app.state.projects.tabs.starts[tab] != failure }, "Retry asked nothing")
  }
}
