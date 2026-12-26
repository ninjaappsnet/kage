import ComposableArchitecture
import Foundation
import Testing
import UIKit

@testable import KageMobileKit

/// An action belongs to the pull request named in its question, whatever the Mac reports while it waits.
extension PullRequestTests {
  enum Change: CaseIterable {
    case replaced
    case merged
    case closed
    case gone

    var news: MacNews {
      switch self {
      case .replaced: .pullRequest(["number": 13, "title": "Delete everything"])
      case .merged: .pullRequest(["state": "MERGED"])
      case .closed: .pullRequest(["state": "CLOSED"])
      case .gone: .nothing
      }
    }

    func reason(_ action: DevicePullRequestAction) -> String {
      switch self {
      case .replaced: "#12 was replaced by #13. \(Self.nothing(action))"
      case .merged: "#12 was merged already. Nothing was sent to Studio."
      case .closed: "#12 was closed already. Nothing was sent to Studio."
      case .gone: "Studio no longer shows #12 for this worktree. \(Self.nothing(action))"
      }
    }

    static func nothing(_ action: DevicePullRequestAction) -> String {
      switch action {
      case .merge: "Nothing was merged."
      case .close: "Nothing was closed."
      case .markReady: "Nothing was marked ready."
      case .rerunFailedJobs: "No jobs were re-run."
      }
    }
  }

  enum Moment: CaseIterable {
    case whileAsked
    case duringFaceID
    case whileConnecting
  }

  static func news(for action: DevicePullRequestAction) -> MacNews {
    .pullRequest(["isDraft": action == .markReady, "checks": action == .rerunFailedJobs ? failing : []])
  }

  /// Taps the action and goes all the way, with the Mac reporting `news` at `moment`.
  static func goOn(
    with action: DevicePullRequestAction, _ phone: NewsPhone, reporting news: MacNews, at moment: Moment
  ) async {
    await phone.phone.type(.lockTapped)
    await phone.tap(action)
    if moment == .whileAsked { await phone.reports(news) }
    if action.needsConfirmation { await phone.confirm(action) }
    if moment == .duringFaceID { await phone.reports(news) }
    await phone.giveFaceID()
    if moment == .whileConnecting { await phone.reports(news) }
    await phone.accept()
  }

  @Test(arguments: Change.allCases, Moment.allCases)
  func aConfirmedActionIsNotSentOnceItsPullRequestChangedAndSaysWhy(change: Change, moment: Moment) async throws {
    for action in [DevicePullRequestAction.merge, .close] {
      let phone = try await Self.showing(.pullRequest())
      await Self.goOn(with: action, phone, reporting: change.news, at: moment)
      #expect(phone.typing.requests == [], "\(action) was sent")
      #expect(phone.pullRequest?.notice == .init(text: change.reason(action), isProblem: true))
      await phone.reports(.pullRequest())
      await phone.unlock()
      #expect(phone.typing.requests == [], "\(action) was sent when the pull request came back")
    }
  }

  @Test(arguments: [DevicePullRequestAction.markReady, .rerunFailedJobs], Change.allCases)
  func anActionWithoutAQuestionIsHeldBackTheSameWay(action: DevicePullRequestAction, change: Change) async throws {
    for moment in [Moment.duringFaceID, .whileConnecting] {
      let phone = try await Self.showing(Self.news(for: action))
      await Self.goOn(with: action, phone, reporting: change.news, at: moment)
      #expect(phone.typing.requests == [])
      #expect(phone.pullRequest?.notice == .init(text: change.reason(action), isProblem: true))
    }
  }

  @Test(arguments: Moment.allCases)
  func aPullRequestThatCanNoLongerBeMergedIsNotMerged(moment: Moment) async throws {
    let phone = try await Self.showing(.pullRequest())
    await Self.goOn(with: .merge, phone, reporting: .pullRequest(["mergeable": "CONFLICTING"]), at: moment)
    #expect(phone.typing.requests == [])
    #expect(
      phone.pullRequest?.notice
        == .init(text: "#12 can't be merged now: Merge conflicts. Nothing was merged.", isProblem: true))
  }

  @Test(arguments: Moment.allCases)
  func aPullRequestThatOnlyGotAnotherTitleIsStillMerged(moment: Moment) async throws {
    let phone = try await Self.showing(.pullRequest())
    await Self.goOn(with: .merge, phone, reporting: .pullRequest(["title": "Another title"]), at: moment)
    #expect(phone.typing.requests == [Self.request(.merge)])
  }

  @Test
  func aPullRequestGoneAfterTheScreenWasClosedIsSaidInAnAlert() async throws {
    let phone = try await Self.showing(.pullRequest())
    await phone.tap(.merge)
    await phone.confirm(.merge)
    await phone.phone.waitForAlerts()
    await phone.send(.shownChanged(nil))
    await phone.reports(.nothing)
    await phone.giveFaceID()
    #expect(phone.typing.requests == [])
    await phone.phone.waitForAlerts()
    #expect(phone.projects.alert?.title == TextState("Nothing Was Sent to Studio"))
    #expect(phone.projects.alert?.message == TextState(Change.gone.reason(.merge)))
  }
}

/// What went wrong is said about one pull request, for as long as that is true and the user hasn't dismissed it.
extension PullRequestTests {
  enum Failure: CaseIterable {
    case refused
    case lost

    @MainActor
    func happen(to phone: NewsPhone) async {
      await phone.tap(.merge)
      await phone.confirm(.merge)
      switch self {
      case .refused: await phone.macAnswers(NewsPhone.refused("Not authorized.", 1))
      case .lost: await phone.phone.after { phone.typing.end() }
      }
    }
  }

  @Test(arguments: Failure.allCases, Change.allCases)
  func aFailureIsGoneOnceItsPullRequestIsMergedClosedReplacedOrGone(failure: Failure, change: Change) async throws {
    let phone = try await Self.unlocked()
    await failure.happen(to: phone)
    #expect(phone.pullRequest?.notice?.isProblem == true)
    #expect(phone.projects.pullRequests.hasProblem(phone.studio))
    await phone.reports(change.news)
    #expect(phone.pullRequest?.notice == nil)
    #expect(!phone.projects.pullRequests.hasProblem(phone.studio), "the row is still marked")
    await phone.reports(.pullRequest())
    #expect(phone.pullRequest?.notice == nil, "it comes back with the pull request")
    #expect(!phone.projects.pullRequests.hasProblem(phone.studio))
  }

  @Test(arguments: Failure.allCases)
  func anAnswerThatComesAfterThePullRequestWasMergedSaysNothingElse(failure: Failure) async throws {
    let phone = try await Self.unlocked()
    await phone.tap(.merge)
    await phone.confirm(.merge)
    await phone.reports(.pullRequest(["state": "MERGED"]))
    #expect(phone.pullRequest?.notice?.text == "Merging #12. Waiting for Studio…")
    if failure == .refused {
      await phone.macAnswers(NewsPhone.refused("Not authorized.", 1))
    } else {
      await phone.phone.after { phone.typing.end() }
    }
    #expect(phone.pullRequest?.notice == nil)
    #expect(!phone.projects.pullRequests.hasProblem(phone.studio))
  }

  @Test(arguments: Failure.allCases)
  func aFailureCanBeDismissedAndARequestUnderWayCannot(failure: Failure) async throws {
    let phone = try await Self.unlocked()
    await failure.happen(to: phone)
    await phone.send(.noticeDismissed(phone.studio))
    #expect(phone.pullRequest?.notice == nil)
    #expect(!phone.projects.pullRequests.hasProblem(phone.studio))
    await phone.reports(.pullRequest())
    #expect(phone.pullRequest?.notice == nil)

    let other = try await Self.unlocked()
    await other.tap(.merge)
    await other.confirm(.merge)
    await other.send(.noticeDismissed(other.studio))
    #expect(other.pullRequest?.notice?.isWorking == true)
  }

  @Test
  func aQuestionKeepsALongTitleShort() async throws {
    let title = "One line " + String(repeating: "very long title ", count: 400)
    let phone = try await Self.unlocked(.pullRequest(["title": title.replacing("One line", with: "One\n\u{202E}line")]))
    await phone.tap(.close)
    #expect(phone.projects.alert?.title == TextState("Close #12 on Studio?"))
    let message = try #require(phone.projects.alert?.message)
    #expect(
      String(state: message)
        == "“\(title.prefix(120))…”. Studio runs it with its own GitHub login. If it fails, Studio shows why.")
  }
}

extension PullRequestTests {
  @Test(.timeLimit(.minutes(2)))
  func throughTheMacsGateAPullRequestReplacedBehindThePhonesBackIsLeftAlone() async throws {
    let paired = try await PairedPhone.paired()
    let worktree = try BenchWorktree(paired.bench, .pullRequest())
    defer { worktree.remove() }
    let phone = try LivePhone(paired)
    let place = MacWorktree(mac: paired.mac.id, worktree: worktree.id)
    let shown = { phone.store.withState { PullRequestContent($0.projects) } }
    phone.store.send(.projects(.pullRequests(.shownChanged(place))))
    try #require(await phone.becomes { if case .pullRequest = shown()?.shown { true } else { false } })
    let ask = PullRequestsAction.Ask(place: place, number: 12, sigil: "#", action: .merge)
    phone.store.send(.projects(.pullRequests(.tapped(ask))))
    try #require(await phone.becomes { phone.store.withState { $0.projects.alert != nil } })
    try worktree.report(.pullRequest(["number": 13]))
    phone.store.send(.projects(.alert(.presented(.pullRequestConfirmed(ask)))))
    #expect(await phone.becomes { shown()?.notice?.isWorking != true })
    #expect(try worktree.asked() == [], "\(shown() as Any)")
    #expect(
      await phone.becomes {
        if case .pullRequest(let details) = shown()?.shown { details.number == 13 } else { false }
      })
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(2)))
  func everyCheckIsListedAndAFailureOnTheScreenCanBeDismissed() async throws {
    let checks = Self.failing + (0..<6).map { ["name": "more \($0)", "status": "IN_PROGRESS"] as [String: Any] }
    let app = try await HostedNewsPhone(.pullRequest(["checks": checks]))
    await app.phone.phone.type(.lockTapped)
    try await app.openPage()
    try await app.tap("Pull request #12 of main: Open")
    _ = await app.reader.finds("tests, Failed")
    let rows = ["tests, Failed", "build, In progress", "docs, Skipped", "more 5, In progress", "lint, Successful"]
    let seen = try await app.labelsWhileScrolling()
    #expect(seen.isSuperset(of: rows), "not listed: \(Set(rows).subtracting(seen))")
    try await app.tap("Re-run Failed Jobs")
    await app.phone.phone.settle()
    await app.phone.phone.after { app.phone.phone.biometrics.fail(.cancelled) }
    #expect(await app.reader.finds { $0.contains("typing wasn't unlocked") } != nil, "\(app.reader.labels)")
    try await app.tap("Dismiss")
    #expect(await app.window.becomes { !app.reader.labels.contains { $0.contains("typing wasn't unlocked") } })
    #expect(app.phone.projects.pullRequests.requests == [:])
  }

  @Test(.timeLimit(.minutes(2)))
  func nothingAPullRequestSaysCanBeTappedByItself() async throws {
    let link = "[here](https://example.invalid)"
    let app = try await HostedNewsPhone(
      .pullRequest([
        "title": "title \(link)", "authorLogin": "author \(link)", "headRefName": "head \(link)",
        "checks": [["name": "check \(link)", "status": "COMPLETED", "conclusion": "SUCCESS"]],
      ]))
    try await app.openPage()
    try await app.tap("Pull request #12 of main: Open")
    for field in ["title", "author", "head", "check"] {
      let shown = try #require(
        await app.reader.finds { $0.contains("\(field) [here]") }, "\(field): \(app.reader.labels)")
      #expect(!shown.accessibilityTraits.contains(.link))
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aLinkSetIntoTheAppsOwnWordsStaysText() async throws {
    let app = try await HostedNewsPhone(.pullRequest(["state": "[here](https://example.invalid)"]))
    try await app.openPage()
    try await app.tap { $0.hasPrefix("Pull request #12 of main") }
    let shown = try #require(await app.reader.finds { $0.hasPrefix("#12 · ") }, "\(app.reader.labels)")
    #expect(shown.accessibilityLabel == "#12 · [Here](Https://Example.Invalid)")
    #expect(!shown.accessibilityTraits.contains(.link))
  }

  @Test(.timeLimit(.minutes(2)))
  func whatIsSaidWhileThePullRequestClosesStillGetsOnScreen() async throws {
    let app = try await HostedNewsPhone(.pullRequest())
    try await app.openPage()
    try await app.tap("Pull request #12 of main: Open")
    _ = await app.reader.finds("Merge Pull Request")
    let root = try #require(app.window.window.rootViewController)
    try #require(await app.window.becomes { root.presentedViewController?.isBeingPresented == false })
    await app.phone.phone.type(.lockTapped)
    await app.phone.tap(.merge)
    await app.phone.confirm(.merge)
    await app.phone.phone.waitForAlerts()
    try #require(await app.window.becomes { root.presentedViewController?.presentedViewController == nil })
    await app.phone.reports(.nothing)
    app.phone.phone.store.send(.projects(.pullRequests(.shownChanged(nil))))
    await app.phone.giveFaceID()
    #expect(app.phone.projects.alert == nil, "shown while the screen still closes")
    try #require(await app.window.becomes { root.presentedViewController == nil })
    await app.phone.phone.waitForAlerts()
    #expect(app.phone.projects.alert?.title == TextState("Nothing Was Sent to Studio"))
    #expect(
      await app.window.becomes { root.presentedViewController is UIAlertController },
      "lost: \(String(describing: root.presentedViewController))")
  }
}
