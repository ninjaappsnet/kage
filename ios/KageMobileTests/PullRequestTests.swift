import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct PullRequestTests {
  static let failing: [[String: Any]] = [
    ["name": "lint", "status": "COMPLETED", "conclusion": "SUCCESS"],
    ["name": "tests", "status": "COMPLETED", "conclusion": "FAILURE"],
    ["name": "build", "status": "IN_PROGRESS"], ["name": "docs", "status": "COMPLETED", "conclusion": "SKIPPED"],
    ["state": "SUCCESS"],
  ]

  static func request(_ action: DevicePullRequestAction) -> DeviceGateRequest {
    .pullRequest(worktreeID: NewsPhone.place, number: 12, action)
  }

  static func showing(_ news: MacNews) async throws -> NewsPhone {
    let phone = try NewsPhone()
    await phone.arrive(news)
    await phone.send(.shownChanged(phone.studio))
    await phone.phone.waitForAlerts()
    return phone
  }

  static func unlocked(_ news: MacNews = .pullRequest()) async throws -> NewsPhone {
    let phone = try await showing(news)
    await phone.unlock()
    return phone
  }

  private static func details(_ changes: [String: Any?]) async throws -> PullRequestContent.Details {
    guard case .pullRequest(let details) = try await showing(.pullRequest(changes)).pullRequest?.shown else {
      throw MacProblem(reason: "no pull request is shown")
    }
    return details
  }

  @Test
  func thePullRequestShowsItsNumberTitleStateAndChecksAsTheMacReportsThem() async throws {
    let details = try await Self.details(["checks": Self.failing])
    #expect(details.heading == "#12")
    #expect(details.title == "Greet people by name")
    #expect(details.state == "Open")
    #expect(details.branches == "main ← greeting")
    #expect(details.author == "octocat")
    #expect(details.checkSummary == "1 failed, 1 in progress, 1 skipped, 2 successful")
    #expect(details.checks.map(\.name) == ["tests", "build", "docs", "Check", "lint"])
    #expect(details.checks.map(\.state.label) == ["Failed", "In progress", "Skipped", "Successful", "Successful"])
    #expect(details.mergeReadiness == "1 check failed")
    #expect(details.actions == [.rerunFailedJobs, .close])
  }

  @Test(arguments: [
    ("OPEN", false, "MERGEABLE", "Open", [DevicePullRequestAction.merge, .close]),
    ("OPEN", false, "UNKNOWN", "Open", [.merge, .close]), ("OPEN", false, "CONFLICTING", "Open", [.close]),
    ("OPEN", true, "MERGEABLE", "Draft", [.markReady, .close]), ("MERGED", false, "UNKNOWN", "Merged", []),
    ("CLOSED", false, "MERGEABLE", "Closed", []), ("LOCKED", false, "MERGEABLE", "Locked", []),
  ])
  func eachStateHasItsNameAndOffersOnlyWhatTheMacWouldOffer(
    state: String, isDraft: Bool, mergeable: String, name: String, actions: [DevicePullRequestAction]
  ) async throws {
    let details = try await Self.details(["state": state, "isDraft": isDraft, "mergeable": mergeable])
    #expect(details.state == name)
    #expect(details.actions == actions)
    #expect(details.checkSummary == nil)
  }

  @Test
  func aMergeRequestIsCalledOne() async throws {
    let phone = try await Self.unlocked(.pullRequest(["numberSigil": "!"]))
    guard case .pullRequest(let details) = phone.pullRequest?.shown else { throw MacProblem(reason: "nothing shown") }
    #expect(details.heading == "!12")
    #expect(details.actions.map { $0.title(details.forge) } == ["Merge Merge Request", "Close Merge Request"])
    await phone.tap(.merge)
    #expect(phone.projects.alert?.title == TextState("Merge !12 on Studio?"))
  }

  @Test
  func aWorktreeWithoutAPullRequestAndAMacTooOldToReportOneAreToldApart() async throws {
    let none = try await Self.showing(.nothing)
    #expect(none.pullRequest?.shown == .some(.none("Studio shows no pull request for this worktree.")))
    let older = try await Self.showing(MacNews())
    #expect(
      older.pullRequest?.shown
        == .olderMac("Studio's Kage is too old to report pull requests. Update Kage on that Mac."))
  }

  @Test(arguments: [
    (DevicePullRequestAction.merge, "Merge #12 on Studio?"), (.close, "Close #12 on Studio?"),
  ])
  func mergeAndCloseAreSentOnlyAfterAConfirmation(action: DevicePullRequestAction, question: String) async throws {
    let phone = try await Self.unlocked()
    await phone.tap(action)
    let alert = try #require(phone.projects.alert)
    #expect(alert.title == TextState(question))
    #expect(
      alert.message
        == TextState(
          "“Greet people by name”. Studio runs it with its own GitHub login. If it fails, Studio shows why."))
    #expect(phone.typing.requests == [])
    await phone.phone.send(.projects(.alert(.dismiss)))
    #expect(phone.projects.alert == nil)
    #expect(phone.typing.requests == [], "cancelling sends it")
    await phone.tap(action)
    #expect(phone.projects.alert == nil, "asked while the last question is still going away")
    await phone.phone.waitForAlerts()
    #expect(phone.projects.alert != nil)
    await phone.confirm(action)
    #expect(phone.typing.requests == [Self.request(action)])
    #expect(phone.projects.alert == nil)
  }

  @Test(arguments: [DevicePullRequestAction.markReady, .rerunFailedJobs])
  func theOthersNeedNoConfirmationAndAreSentOncePerTap(action: DevicePullRequestAction) async throws {
    let phone = try await Self.unlocked(.pullRequest(["isDraft": true, "checks": Self.failing]))
    await phone.tap(action)
    #expect(phone.projects.alert == nil)
    #expect(phone.typing.requests == [Self.request(action)])
    #expect(phone.pullRequest?.notice?.isWorking == true)
    await phone.tap(action)
    await phone.tap(.close)
    #expect(phone.projects.alert == nil)
    #expect(phone.typing.requests.count == 1, "another is sent while the Mac hasn't answered")
    await phone.macAnswers()
    #expect(phone.pullRequest?.notice?.text == "Studio took the request. If it fails there, Studio shows why.")
    #expect(phone.typing.requests.count == 1)
    await phone.tap(action)
    #expect(phone.typing.requests.count == 2)
  }

  @Test
  func whatTheMacTookIsSaidUntilThePullRequestChanges() async throws {
    let phone = try await Self.unlocked()
    await phone.tap(.merge)
    await phone.confirm(.merge)
    await phone.macAnswers()
    await phone.reports(.pullRequest())
    #expect(phone.pullRequest?.notice != nil)
    await phone.reports(.pullRequest(["state": "MERGED"]))
    #expect(phone.pullRequest?.notice == nil)
    #expect(phone.phone.problems == [])
  }

  @Test(arguments: DevicePullRequestAction.allCases)
  func withTypingLockedItAsksForFaceIDFirstAndSendsNothingUntilThatSucceeds(
    action: DevicePullRequestAction
  ) async throws {
    let news = MacNews.pullRequest(
      action == .merge
        ? [:] : ["isDraft": action == .markReady, "checks": action == .rerunFailedJobs ? Self.failing : []])
    let phone = try await Self.showing(news)
    await phone.phone.type(.lockTapped)
    await phone.tap(action)
    if action.needsConfirmation {
      #expect(!phone.phone.biometrics.isAsking, "asks for Face ID before the confirmation")
      await phone.confirm(action)
    }
    #expect(phone.phone.biometrics.isAsking)
    #expect(phone.typing.connection == nil)
    await phone.giveFaceID()
    #expect(phone.typing.requests == [])
    await phone.accept()
    #expect(phone.typing.requests == [Self.request(action)])
    await phone.macAnswers()
    #expect(phone.pullRequest?.notice?.isProblem == false)
  }

  @Test
  func theMacsFailureIsShownOnTheScreenAndMarkedOnTheRow() async throws {
    let phone = try await Self.unlocked()
    await phone.tap(.merge)
    await phone.confirm(.merge)
    await phone.macAnswers(NewsPhone.refused("Error: Not authorized.", 1))
    #expect(phone.pullRequest?.notice == .init(text: "It wasn't merged. Not authorized.", isProblem: true))
    #expect(phone.projects.pullRequests.hasProblem(phone.studio))
    await phone.reports(.pullRequest(["title": "Another title"]))
    #expect(phone.pullRequest?.notice?.isProblem == true, "the failure goes before it was read")
    await phone.tap(.close)
    await phone.confirm(.close)
    #expect(phone.pullRequest?.notice == .init(text: "Closing #12. Waiting for Studio…", isWorking: true))
    #expect(!phone.projects.pullRequests.hasProblem(phone.studio))

    await phone.phone.after { phone.typing.end() }
    #expect(
      phone.pullRequest?.notice
        == .init(text: TypingActionProblem.interrupted.localizedDescription, isProblem: true))
    #expect(phone.typing.requests.count == 2)
  }

  @Test
  func aQuestionIsTakenBackWhenTheAppWasLeftOrTheScreenClosed() async throws {
    let phone = try await Self.unlocked()
    await phone.tap(.merge)
    await phone.send(.shownChanged(nil))
    #expect(phone.projects.alert == nil)
    await phone.send(.shownChanged(phone.studio))
    await phone.phone.waitForAlerts()
    #expect(phone.projects.alert == nil)
    await phone.tap(.merge)
    #expect(phone.projects.alert != nil, "the question can't be asked again")
    await phone.phone.send(.scenePhaseChanged(.background))
    #expect(phone.projects.alert == nil)
    #expect(phone.projects.pullRequests.shown == phone.studio)
    await phone.phone.waitForAlerts()
    #expect(phone.projects.alert == nil)
    #expect(phone.typing.requests == [])
  }

  @Test
  func aQuestionBehindATabsFailureWaitsForItAndIsTakenBackWithTheScreen() async throws {
    let phone = try await Self.unlocked()
    await phone.phone.send(.projects(.tabs(.newTapped(phone.studio.mac, worktree: "/gone", .shell))))
    await phone.tap(.merge)
    #expect(phone.projects.alert?.title == TextState("Couldn't Open a New Tab"), "the failure was pushed aside")
    await phone.phone.dismissAlert()
    await phone.phone.waitForAlerts()
    #expect(phone.projects.alert?.title == TextState("Merge #12 on Studio?"))
    await phone.confirm(.merge)
    #expect(phone.typing.requests == [Self.request(.merge)])
  }

  @Test
  func aQuestionIsAnsweredOnceAndNothingIsSentWithoutOne() async throws {
    let phone = try await Self.unlocked()
    await withKnownIssue { await phone.confirm(.merge) }
    #expect(phone.typing.requests == [], "sent though nothing was asked")
    await phone.tap(.merge)
    await phone.confirm(.close)
    #expect(phone.typing.requests == [], "sent though something else was asked")
    await phone.phone.waitForAlerts()
    await phone.tap(.merge)
    await phone.confirm(.merge)
    await phone.macAnswers()
    await withKnownIssue { await phone.confirm(.merge) }
    #expect(phone.typing.requests == [Self.request(.merge)], "one answer is sent twice")
  }

  @Test
  func anAlertIsShownByTheScreenOnTopOnlyAndNotWhileTheAppIsLocked() async throws {
    let phone = try await Self.unlocked()
    await phone.phone.send(.projects(.tabs(.newTapped(phone.studio.mac, worktree: "/gone", .shell))))
    let title = TextState("Couldn't Open a New Tab")
    #expect(phone.projects.alertOverNews?.title == title)
    #expect(phone.phone.state.shownAlert == nil, "the screen under the pull request shows it too")
    await phone.send(.shownChanged(nil))
    #expect(phone.projects.alert == nil, "shown while the pull request still closes")
    await phone.phone.waitForAlerts()
    #expect(phone.phone.state.shownAlert?.title == title)
    await phone.phone.send(.scenePhaseChanged(.background))
    #expect(phone.projects.alertOverNews == nil, "shown while the app is locked")
  }

  @Test
  func forgettingTheMacClosesItsPullRequest() async throws {
    let phone = try await Self.unlocked()
    await phone.tap(.merge)
    await phone.confirm(.merge)
    await phone.phone.send(.projects(.forgetTapped(phone.phone.studio.id)))
    await phone.phone.waitForAlerts()
    await phone.phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.phone.studio.id)))))
    #expect(phone.projects.pullRequests == PullRequestsState())
  }

  @Test(.timeLimit(.minutes(2)))
  func throughTheMacsGateAnActionReachesKageOnceAndItsFailureComesBack() async throws {
    let paired = try await PairedPhone.paired()
    let worktree = try BenchWorktree(paired.bench, .pullRequest())
    var news = MacNews.pullRequest()
    news.refuses = "The pull request can't be merged."
    let refusing = try BenchWorktree(paired.bench, news)
    defer {
      worktree.remove()
      refusing.remove()
    }
    let phone = try LivePhone(paired)
    for (bench, text) in [
      (worktree, "Contract Mac took the request. If it fails there, Contract Mac shows why."),
      (refusing, "It wasn't merged. The pull request can't be merged."),
    ] {
      let place = MacWorktree(mac: paired.mac.id, worktree: bench.id)
      let shown = { phone.store.withState { PullRequestContent($0.projects) } }
      let ask = PullRequestsAction.Ask(place: place, number: 12, sigil: "#", action: .merge)
      phone.store.send(.projects(.pullRequests(.shownChanged(place))))
      try #require(await phone.becomes { if case .pullRequest = shown()?.shown { true } else { false } })
      phone.store.send(.projects(.pullRequests(.tapped(ask))))
      #expect(try bench.asked() == [])
      try #require(await phone.becomes { phone.store.withState { $0.projects.alert != nil } })
      phone.store.send(.projects(.alert(.presented(.pullRequestConfirmed(ask)))))
      #expect(await phone.becomes { shown()?.notice?.isWorking == false })
      #expect(shown()?.notice?.text == text)
      #expect(try bench.asked() == ["host-pull-request merge"])
    }
    await phone.leave()
  }
}

extension PullRequestTests {
  @Test(.timeLimit(.minutes(2)))
  func theRowOpensThePullRequestMergingItTakesTwoTapsAndAFailureIsMarkedAtTheRow() async throws {
    let app = try await HostedNewsPhone(.pullRequest(["checks": [Self.failing[0]]]))
    await app.phone.phone.type(.lockTapped)
    try await app.tap("Pull request #12 of main: Open")
    #expect(await app.reader.finds("Greet people by name") != nil, "\(app.reader.labels)")
    #expect(await app.reader.finds("#12 · Open") != nil)
    #expect(await app.reader.finds("1 successful") != nil)
    #expect(await app.reader.finds("lint, Successful") != nil, "\(app.reader.labels)")
    await app.phone.phone.waitForAlerts()
    try await app.tap("Merge Pull Request")
    #expect(await app.reader.finds("Merge #12 on Studio?") != nil, "\(app.reader.labels)")
    #expect(app.phone.typing.requests == [])
    #expect(!app.phone.phone.biometrics.isAsking)
    try await app.tap("Merge")
    #expect(await app.window.becomes { app.phone.phone.biometrics.isAsking })
    await app.phone.giveFaceID()
    await app.phone.accept()
    #expect(app.phone.typing.requests == [Self.request(.merge)])
    await app.phone.macAnswers(NewsPhone.refused("Not authorized.", 1))
    #expect(await app.reader.finds("It wasn't merged. Not authorized.") != nil, "\(app.reader.labels)")
    try await app.tap("Done")
    #expect(await app.window.becomes { app.phone.projects.pullRequests.shown == nil })
    #expect(
      await app.reader.finds("Pull request #12 of main: Open, the last request failed") != nil,
      "\(app.reader.labels)")
  }

  @Test(.timeLimit(.minutes(2)))
  func aTabsFailureShowsOverTheUnreadListWhichStays() async throws {
    let app = try await HostedNewsPhone(.unread([MacNews.notification(UUID(), tab: nil, body: "Finished")]))
    try await app.tap("1 unread notification")
    try #require(await app.reader.finds { $0.contains("Finished") } != nil)
    await app.phone.phone.waitForAlerts()
    await app.phone.phone.send(.projects(.tabs(.newTapped(app.phone.studio.mac, worktree: "/gone", .shell))))
    #expect(await app.reader.finds("Couldn't Open a New Tab") != nil, "\(app.reader.labels)")
    try await app.tap("OK")
    #expect(await app.window.becomes { app.phone.projects.alert == nil })
    #expect(await app.reader.finds { $0.contains("Finished") } != nil, "\(app.reader.labels)")
    #expect(app.phone.projects.unread.isShown)
  }
}
