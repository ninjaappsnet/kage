import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct NotificationReadTests {
  private static let (first, second) = (UUID(), UUID())
  private static let both = MacNews.unread([MacNews.notification(second, at: 2), MacNews.notification(first, at: 1)])
  private static let onlySecond = MacNews.unread([MacNews.notification(second, at: 2)])

  private static func request(_ id: UUID?) -> DeviceGateRequest {
    .readNotifications(worktreeID: NewsPhone.place, notificationID: id)
  }

  private func unlocked(_ news: MacNews = both) async throws -> NewsPhone {
    let phone = try NewsPhone()
    await phone.arrive(news)
    await phone.unlock()
    return phone
  }

  @Test
  func markReadReachesTheMacHidesItAtOnceAndUntilASnapshotAskedForAfterTheAnswer() async throws {
    let phone = try await unlocked()
    #expect(phone.ids == [Self.second, Self.first])
    await phone.markRead(Self.first)
    #expect(phone.typing.requests == [Self.request(Self.first)])
    #expect(phone.ids == [Self.second])
    #expect(phone.unread.count == 1)

    await phone.reports(Self.both)
    #expect(phone.ids == [Self.second], "a snapshot shows it again while the Mac hasn't answered")
    await phone.ask()
    await phone.macAnswers()
    await phone.answer(Self.both)
    #expect(phone.ids == [Self.second], "a snapshot asked for before the Mac answered shows it again")
    await phone.reports(Self.onlySecond)
    #expect(phone.ids == [Self.second])
    #expect(phone.projects.unread.reads[phone.phone.studio.id]?.reads == [])

    await phone.reports(Self.both)
    #expect(phone.ids == [Self.second, Self.first], "what the Mac reports after its answer isn't shown")
    #expect(phone.phone.problems == [])
  }

  @Test
  func markingAWorktreeReadHidesAllOfItEvenWhatTheSnapshotDoesNotList() async throws {
    let phone = try await unlocked(.unread([MacNews.notification(Self.first)], count: 12))
    #expect(phone.unread.count == 12)
    await phone.markRead(nil)
    #expect(phone.typing.requests == [Self.request(nil)])
    #expect(phone.unread.count == 0)
    #expect(phone.unread.macs == [])
    await phone.macAnswers()
    await phone.reports(.nothing)
    await phone.reports(Self.onlySecond)
    #expect(phone.ids == [Self.second], "a new notification stays hidden")
  }

  @Test
  func whatTheMacRefusesComesBackWithItsReasonAndIsSentAgainOnlyOnATap() async throws {
    let phone = try await unlocked()
    await phone.markRead(Self.first)
    await phone.macAnswers(NewsPhone.refused("Kage has no such session, tab or pull request."))
    let item = phone.unread.macs.first?.items.last
    #expect(item?.id == Self.first)
    #expect(item?.problem == "Kage has no such session, tab or pull request.")
    #expect(phone.unread.hasProblem)
    await phone.reports(Self.both)
    #expect(phone.unread.macs.first?.items.last?.problem != nil)
    #expect(phone.typing.requests.count == 1)

    await phone.markRead(Self.first)
    #expect(phone.typing.requests.count == 2)
    #expect(phone.ids == [Self.second])
    #expect(!phone.unread.hasProblem)
    await phone.macAnswers(NewsPhone.refused("", 1))
    #expect(phone.unread.macs.first?.items.last?.problem == "This Mac couldn't carry out the request.")
    await phone.reports(Self.onlySecond)
    #expect(!phone.unread.hasProblem)
  }

  @Test
  func aRefusalForAWorktreeIsSaidAtTheWorktree() async throws {
    let phone = try await unlocked()
    await phone.markRead(nil)
    await phone.macAnswers(NewsPhone.refused("Error: Kage isn't running.", 69))
    await phone.macAnswers(NewsPhone.refused("Error: Kage isn't running.", 69))
    await phone.reports(Self.both)
    #expect(phone.ids == [Self.second, Self.first])
    #expect(phone.unread.macs.first?.notes.map(\.problem) == ["Kage isn't running."])
    #expect(phone.unread.macs.first?.notes.map(\.text) == ["app · main"])
  }

  @Test
  func withTypingLockedItAsksForFaceIDFirstAndSendsNothingUntilThatSucceeds() async throws {
    let phone = try NewsPhone()
    await phone.arrive(Self.both)
    await phone.phone.type(.lockTapped)
    await phone.markRead(Self.first)
    #expect(phone.phone.biometrics.isAsking)
    #expect(phone.ids == [Self.second])
    #expect(phone.typing.connection == nil)
    await phone.giveFaceID()
    await phone.accept()
    #expect(phone.typing.requests == [Self.request(Self.first)])

    let other = try NewsPhone()
    await other.arrive(Self.both)
    await other.phone.type(.lockTapped)
    await other.markRead(Self.first)
    await other.phone.after { other.phone.biometrics.fail(.cancelled) }
    #expect(other.ids == [Self.second, Self.first])
    #expect(
      other.unread.macs.first?.items.last?.problem == "Nothing was done on the Mac: typing wasn't unlocked.")
    #expect(other.typing.requests == [])
    #expect(other.typing.endpoints == [])
  }

  @Test
  func aDeviceThatMayOnlyWatchSaysHowToAllowIt() async throws {
    let phone = try NewsPhone()
    await phone.arrive(Self.both)
    await phone.markRead(Self.first)
    await phone.phone.after { phone.typing.refuse(KageSSHError.notAccepted) }
    #expect(
      phone.unread.macs.first?.items.last?.problem
        == "Nothing was done on the Mac. Typing is off for this device on Studio. To allow it, "
        + "open Kage on that Mac and choose Settings → iPhone & iPad.")
  }

  @Test(arguments: [true, false])
  func whenTheAnswerIsLostTheNextSnapshotSaysWhetherItWasRead(wasRead: Bool) async throws {
    let phone = try await unlocked()
    await phone.ask()
    await phone.markRead(Self.first)
    await phone.phone.after { phone.typing.end() }
    #expect(phone.ids == [Self.second], "what the Mac may have marked read shows as unread again")
    await phone.answer(Self.both)
    #expect(phone.ids == [Self.second], "a snapshot asked for before the connection broke decides")
    await phone.reports(wasRead ? Self.onlySecond : Self.both)
    #expect(phone.ids == (wasRead ? [Self.second] : [Self.second, Self.first]))
    #expect(
      phone.unread.macs.first?.items.map(\.problem)
        == (wasRead ? [nil] : [nil, TypingActionProblem.interrupted.errorDescription]))
    #expect(phone.typing.requests.count == 1)
  }

  @Test
  func tappingTwiceSendsOnceAndReadsOfOthersAreLeftAlone() async throws {
    let phone = try await unlocked()
    await phone.markRead(Self.first)
    await phone.markRead(Self.first)
    #expect(phone.typing.requests.count == 1)
    await phone.markRead(nil)
    #expect(phone.typing.requests == [Self.first, Self.second].map(Self.request), "one under way is sent again")
    await phone.markRead(Self.second)
    await phone.markRead(nil)
    #expect(phone.typing.requests.count == 2)

    await phone.phone.type(.delegate(.actionAnswered(UUID(), .success(NewsPhone.refused("not ours")))))
    #expect(phone.unread.count == 0)
    await phone.macAnswers(NewsPhone.refused("gone"), at: 0)
    #expect(phone.ids == [Self.first], "the second is still being marked")
  }

  @Test
  func aReadAskedForWhileTheMacTypesElsewhereComesBackAtOnce() async throws {
    let phone = try NewsPhone()
    await phone.arrive(Self.both)
    await phone.markRead(Self.first)
    await phone.giveFaceID()
    await phone.markRead(Self.second)
    #expect(phone.ids == [Self.second])
    #expect(phone.unread.macs.first?.items.first?.problem == TypingActionProblem.busy.errorDescription)
    await phone.accept()
    #expect(phone.typing.requests == [Self.request(Self.first)])
  }

  @Test
  func readsOfAForgottenMacAreForgottenWithIt() async throws {
    let phone = try await unlocked()
    await phone.markRead(Self.first)
    await phone.phone.send(.projects(.forgetTapped(phone.phone.studio.id)))
    await phone.phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.phone.studio.id)))))
    #expect(phone.projects.unread.reads == [:])
    #expect(phone.unread.count == 0)
    await phone.markRead(Self.second)
    #expect(phone.projects.unread.reads == [:])
  }

  @Test(.timeLimit(.minutes(2)))
  func throughTheMacsGateOneThenAllAreReadAndARefusalSaysWhatTheGateSaid() async throws {
    let paired = try await PairedPhone.paired()
    let worktree = try BenchWorktree(
      paired.bench, .unread([MacNews.notification(Self.second, at: 2), MacNews.notification(Self.first)], count: 6))
    let refusing = try BenchWorktree(
      paired.bench, MacNews(unreadCount: 1, notifications: [MacNews.notification(UUID())], refuses: "Not today."))
    defer {
      worktree.remove()
      refusing.remove()
    }
    let phone = try LivePhone(paired)
    let place = MacWorktree(mac: paired.mac.id, worktree: worktree.id)
    let mine = { phone.unread.macs.flatMap(\.items).filter { $0.place == place } }
    let notes = { phone.unread.macs.flatMap(\.notes).filter { $0.id == place } }
    try #require(await phone.becomes { mine().count == 2 })

    phone.store.send(.projects(.unread(.markReadTapped(place, Self.first))))
    #expect(mine().map(\.id) == [Self.second])
    #expect(await phone.becomes { phone.readsUnderWay == 0 })
    #expect(mine().map(\.id) == [Self.second])
    #expect(try worktree.asked() == ["host-notifications read \(Self.first.uuidString)"])

    try worktree.report(.unread([], count: 5))
    phone.store.send(.projects(.unread(.markReadTapped(place, Self.second))))
    let reason = DeviceGateRefusal.unknownTarget.message
    #expect(await phone.becomes { phone.reads?.problems.map(\.reason) == [reason] }, "\(phone.reads as Any)")

    try #require(await phone.becomes { mine().isEmpty && notes().map(\.unlisted) == [5] })
    phone.store.send(.projects(.unread(.markReadTapped(place, nil))))
    #expect(mine().isEmpty && notes().isEmpty)
    #expect(await phone.becomes { phone.readsUnderWay == 0 })
    #expect(mine().isEmpty && notes().isEmpty)
    #expect(try worktree.asked().last == "host-notifications read")

    let other = MacWorktree(mac: paired.mac.id, worktree: refusing.id)
    phone.store.send(.projects(.unread(.markReadTapped(other, nil))))
    #expect(
      await phone.becomes {
        phone.unread.macs.flatMap(\.items).first { $0.place == other }?.problem == "Not today."
      }, "\(phone.unread)")
    await phone.leave()
  }
}

extension LivePhone {
  fileprivate var reads: NotificationReads? { store.withState { $0.projects.unread.reads[mac.id] } }
  fileprivate var readsUnderWay: Int { reads?.reads.count ?? 0 }
}

extension NotificationReadTests {
  @Test(.timeLimit(.minutes(2)))
  func theMenuBesideANotificationMarksItOrItsWholeWorktreeReadAndSaysWhyItCouldNot() async throws {
    let app = try await HostedNewsPhone(
      .unread([
        MacNews.notification(Self.second, body: "Newer", at: 2),
        MacNews.notification(Self.first, title: "codex", body: "Older"),
      ]))
    await app.phone.phone.type(.lockTapped)
    try await app.tap("2 unread notifications")
    #expect(await app.reader.choose("Mark as Read", inMenuOf: "Options for Codex"), "\(app.reader.labels)")
    await app.phone.phone.settle()
    #expect(app.phone.phone.biometrics.isAsking, "the tap didn't arrive")
    #expect(await app.window.becomes { !app.reader.labels.contains { $0.contains("Older") } }, "\(app.reader.labels)")
    await app.phone.phone.after { app.phone.phone.biometrics.fail(.notRecognized) }
    let row = await app.reader.finds { $0.contains("Older") && $0.contains("typing wasn't unlocked") }
    #expect(row != nil, "\(app.reader.labels)")
    #expect(app.phone.typing.requests == [])

    #expect(await app.reader.choose("Mark All in app · main as Read", inMenuOf: "Options for Claude Code"))
    await app.phone.phone.settle()
    await app.phone.giveFaceID()
    await app.phone.accept()
    #expect(app.phone.typing.requests == [Self.request(Self.second)])
    await app.phone.macAnswers()
    #expect(app.phone.typing.requests == [Self.request(Self.second), Self.request(Self.first)])
    #expect(await app.reader.finds("No Unread Notifications") != nil, "\(app.reader.labels)")
  }
}
