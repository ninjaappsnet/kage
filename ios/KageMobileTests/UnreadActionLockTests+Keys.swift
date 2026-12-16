import ComposableArchitecture
import Foundation
import Testing
import UIKit

@testable import KageMobileKit

extension UnreadActionLockTests {
  enum Presented: CaseIterable {
    case unreadList
    case pullRequest
    case mergeQuestion
    case closeQuestion
    case failureOverThePullRequest
  }

  private static let news = MacSnapshot.studio().answer([
    NewsPhone.place: {
      var news = MacNews.pullRequest()
      news.notifications = [MacNews.notification(UUID(), body: "May I?")]
      news.unreadCount = 1
      return news
    }()
  ])

  @Test(.timeLimit(.minutes(2)), arguments: Presented.allCases)
  func keysOverTheUnreadListAPullRequestAndItsQuestionsNeverReachTheSessionAndChooseNothing(
    presented: Presented
  ) async throws {
    let typing = try await HostedTyping()
    try typing.terminal().pasteboardText = { "pasted" }
    try typing.tapTerminal()
    try typing.press(.one)
    try #require(await typing.writes(["1"]))
    let requestsBefore = typing.phone.requests.count

    try await typing.present(presented, Self.news)
    try typing.press(.one)
    try typing.press(.enter)
    try typing.press(.letterV, holding: .command)
    try typing.press(.down)
    try typing.press(.escape)
    _ = await typing.window.becomes(within: 2) { typing.cover == nil }
    await typing.phone.settle()
    #expect(typing.written == ["1"], "a key reached the session")
    #expect(typing.phone.requests.count == requestsBefore, "a key chose something in what covered the session")

    let projects = { typing.phone.state.projects }
    #expect(projects().alert == nil, "Escape didn't close the alert")
    await typing.phone.send(.projects(.pullRequests(.shownChanged(nil))))
    await typing.phone.send(.projects(.unread(.shownChanged(false))))
    #expect(await typing.isUncovered())
    #expect(await typing.window.becomes { typing.isTerminalFocused })
    for _ in 0..<3 where !typing.written.contains("2") {
      try typing.press(.two)
      _ = await typing.window.becomes(within: 2) { typing.written.contains("2") }
    }
    #expect(typing.written == ["1", "2"])
  }
}

extension HostedTyping {
  fileprivate func present(_ presented: UnreadActionLockTests.Presented, _ news: KageSSHOutput) async throws {
    await phone.waitForConnections(.seconds(10))
    try #require(phone.view(phone.studio).asksInFlight == 1)
    await phone.after { phone.view(phone.studio).answer(.success(news)) }
    let place = MacWorktree(mac: phone.studio.id, worktree: NewsPhone.place)
    guard presented != .unreadList else {
      await phone.send(.projects(.unread(.shownChanged(true))))
      return try #require(await isCovered())
    }
    await phone.send(.projects(.pullRequests(.shownChanged(place))))
    try #require(await isCovered())
    await phone.waitForAlerts()
    switch presented {
    case .unreadList, .pullRequest: return
    case .mergeQuestion, .closeQuestion:
      let action = presented == .mergeQuestion ? DevicePullRequestAction.merge : .close
      let ask = PullRequestsAction.Ask(place: place, number: 12, sigil: "#", action: action)
      await phone.send(.projects(.pullRequests(.tapped(ask))))
    case .failureOverThePullRequest:
      await phone.send(.projects(.tabs(.newTapped(phone.studio.id, worktree: "/gone", .shell))))
    }
    try #require(await window.becomes { self.cover?.presentedViewController is UIAlertController })
    try #require(await window.becomes { self.cover?.presentedViewController?.isBeingPresented == false })
  }
}
