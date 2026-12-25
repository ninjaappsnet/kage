import ComposableArchitecture
import Testing
import UIKit

@testable import KageMobileKit

@Suite(.serialized, .onMainSerialExecutor)
@MainActor
struct TabPresentationKeysTests {
  enum Presented: CaseIterable {
    case closeQuestion
    case failureAlert
    case newTabMenu
    case sessionMenu
  }

  @Test(.timeLimit(.minutes(2)), arguments: Presented.allCases)
  func returnAndEscapeOverWhatTheTabsFeaturePresentsNeverReachTheSession(presented: Presented) async throws {
    let typing = try await HostedTyping()
    try typing.terminal().pasteboardText = { "pasted" }
    try typing.tapTerminal()
    try typing.press(.one)
    try #require(await typing.writes(["1"]))

    try await typing.present(presented)
    let requestsBefore = typing.phone.requests.count
    try typing.press(.one)
    try typing.press(.enter)
    try typing.press(.letterV, holding: .command)
    try typing.press(.down)
    #expect(try await typing.isUncoveredByEscape(), "Escape didn't reach what covers the session")
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    #expect(typing.phone.requests.count == requestsBefore, "a key chose something in what covered the session")
    let terminal = try typing.terminal()
    #expect(
      await typing.window.becomes { !Presentations.cover(terminal) && !typing.phone.typingState.isCovered },
      "the session is still treated as covered")
    for _ in 0..<3 where !typing.written.contains("2") {
      try typing.press(.two)
      _ = await typing.window.becomes(within: 2) { typing.written.contains("2") }
    }
    #expect(typing.written == ["1", "2"])
  }
}

extension HostedTyping {
  fileprivate func present(_ presented: TabPresentationKeysTests.Presented) async throws {
    let tab = try #require(phone.tab(.second))
    switch presented {
    case .closeQuestion:
      await phone.tap(.closeTapped(tab))
    case .failureAlert:
      await phone.tap(.closeTapped(tab))
      await phone.answerQuestion(toClose: tab)
      try #require(await isUncovered())
      await phone.after { phone.typing.answerRun(.success(.failed("The Mac could not close it."))) }
      await phone.waitForAlerts()
      try #require(await window.becomes { self.phone.alertTitle != nil })
    case .newTabMenu:
      guard window.window.traitCollection.horizontalSizeClass == .regular else {
        try Test.cancel("The list of tabs is not beside the session on this device.")
      }
      let page = SessionListPage.project(ProjectPlace(mac: phone.studio.id, project: "/app"))
      await phone.send(.projects(.sessionList(.pagesChanged([page]))))
      try #require(await AccessibilityClient(window).finds("New Tab in main")?.accessibilityActivate() == true)
    case .sessionMenu:
      let reader = AccessibilityClient(window)
      try #require(await reader.finds("Tab Options") != nil, "\(reader.labels)")
      try #require(await reader.barMenuItem("Close Tab", inMenuOf: "Tab Options") != nil)
    }
    try #require(await isCovered())
  }
}
