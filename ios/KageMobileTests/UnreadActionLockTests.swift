import Foundation
import Testing

@testable import KageMobileKit

/// Every tap of this slice that waits for Face ID runs on that Face ID or never.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct UnreadActionLockTests {
  enum Tap: CaseIterable {
    case markOneRead
    case markAllRead
    case merge
    case close
    case markReady
    case rerunFailedJobs

    static let notification = UUID()

    var request: DeviceGateRequest {
      switch self {
      case .markOneRead, .markAllRead:
        .readNotifications(worktreeID: NewsPhone.place, notificationID: Self.notification)
      default: .pullRequest(worktreeID: NewsPhone.place, number: 12, pullRequest ?? .merge)
      }
    }

    var pullRequest: DevicePullRequestAction? {
      switch self {
      case .markOneRead, .markAllRead: nil
      case .merge: .merge
      case .close: .close
      case .markReady: .markReady
      case .rerunFailedJobs: .rerunFailedJobs
      }
    }

    var news: MacNews {
      let failed: [[String: Any]] = self == .rerunFailedJobs ? [["name": "tests", "conclusion": "FAILURE"]] : []
      var news = MacNews.pullRequest(["isDraft": self == .markReady, "checks": failed])
      news.unreadCount = 1
      news.notifications = [MacNews.notification(Self.notification)]
      return news
    }
  }

  enum GivenUp: CaseIterable {
    case notRecognized
    case cancelled
    case lockedByHand
    case leftWhileAsking
    case leftWhileConnecting
    case macStopsWhileConnecting
  }

  private static func tapped(_ tap: Tap) async throws -> NewsPhone {
    let phone = try NewsPhone()
    await phone.arrive(tap.news)
    await phone.send(.shownChanged(phone.studio))
    await phone.phone.type(.lockTapped)
    await make(tap, phone)
    #expect(phone.phone.biometrics.isAsking)
    return phone
  }

  private static func make(_ tap: Tap, _ phone: NewsPhone) async {
    guard let action = tap.pullRequest else {
      return await phone.markRead(tap == .markOneRead ? Tap.notification : nil)
    }
    await phone.tap(action)
    if action.needsConfirmation { await phone.confirm(action) }
  }

  private static func giveUp(_ how: GivenUp, _ phone: NewsPhone) async {
    let whole = phone.phone
    switch how {
    case .notRecognized: await whole.after { whole.biometrics.fail() }
    case .cancelled: await whole.after { whole.biometrics.fail(.cancelled) }
    case .lockedByHand: await whole.type(.lockTapped)
    case .leftWhileAsking: await whole.send(.scenePhaseChanged(.background))
    case .leftWhileConnecting:
      await phone.giveFaceID()
      await whole.send(.scenePhaseChanged(.background))
      await whole.after { phone.typing.end() }
    case .macStopsWhileConnecting:
      await phone.giveFaceID()
      await whole.after { phone.typing.refuse(KageSSHError.unreachable) }
    }
  }

  @Test(arguments: Tap.allCases)
  func itRunsOnceOnTheFaceIDThatOpenedTheApp(tap: Tap) async throws {
    let phone = try NewsPhone()
    await phone.arrive(tap.news)
    await phone.send(.shownChanged(phone.studio))
    await Self.make(tap, phone)
    await phone.accept()
    #expect(phone.typing.requests == [tap.request])
    #expect(phone.phone.biometrics.asked == 1)
    #expect(phone.phone.problems == [])
  }

  @Test(arguments: Tap.allCases)
  func itRunsOnceOnItsOwnFaceID(tap: Tap) async throws {
    let phone = try await Self.tapped(tap)
    #expect(phone.typing.endpoints == [])
    await phone.giveFaceID()
    #expect(phone.typing.requests == [])
    await phone.accept()
    #expect(phone.typing.requests == [tap.request])
    await phone.macAnswers()
    await phone.phone.show(.first)
    #expect(phone.typing.requests == [tap.request])
    #expect(phone.phone.problems == [])
  }

  @Test(arguments: Tap.allCases, GivenUp.allCases)
  func givenUpItNeverRunsAlsoNotAfterALaterFaceID(tap: Tap, how: GivenUp) async throws {
    let phone = try await Self.tapped(tap)
    await Self.giveUp(how, phone)
    #expect(phone.typing.requests == [])
    let state = phone.projects
    #expect(state.unread.reads[phone.phone.studio.id]?.reads ?? [] == [], "it still waits")
    #expect(!state.pullRequests.requests.values.contains { $0.outcome == .asked }, "it still waits")
    let said =
      tap.pullRequest == nil
      ? state.unread.reads[phone.phone.studio.id]?.problems.map(\.reason).first : phone.pullRequest?.notice?.text
    #expect(said?.contains("Nothing was done on the Mac") == true, "\(said ?? "nothing is said")")

    if how == .leftWhileAsking || how == .leftWhileConnecting {
      for view in phone.phone.views.values { await phone.phone.after { view.end() } }
      await phone.phone.send(.scenePhaseChanged(.active))
      await phone.comesBack(tap.news)
    }
    await phone.phone.type(
      .faceIDAnswered(.init(attempt: phone.phone.typingState.attempt, result: .success(ScriptedBiometrics.pass()))))
    #expect(phone.typing.requests == [], "a late Face ID answer runs it")
    await phone.unlock()
    #expect(phone.phone.typingState.lock == .unlocked)
    #expect(phone.typing.requests == [], "a later Face ID runs it")
  }
}
