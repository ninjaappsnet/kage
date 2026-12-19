import Foundation
import Testing

@testable import KageMobileKit

/// Mark All is for what was on screen when it was tapped.
extension NotificationReadTests {
  private static let (old, older, new) = (UUID(), UUID(), UUID())
  private static let shown = [MacNews.notification(old, at: 2), MacNews.notification(older, at: 1)]
  private static let withANewOne = [MacNews.notification(new, body: "May I delete it?", at: 9)] + shown

  private static func reads(_ ids: UUID?...) -> [DeviceGateRequest] {
    ids.map { .readNotifications(worktreeID: NewsPhone.place, notificationID: $0) }
  }

  private static func waiting() async throws -> NewsPhone {
    let phone = try NewsPhone()
    await phone.arrive(.unread(shown))
    await phone.phone.type(.lockTapped)
    await phone.markRead(nil)
    return phone
  }

  @Test(arguments: [true, false])
  func aNotificationThatArrivesWhileMarkAllWaitsStaysUnread(arrivesDuringFaceID: Bool) async throws {
    let phone = try await Self.waiting()
    #expect(phone.ids == [])
    if arrivesDuringFaceID { await phone.reports(.unread(Self.withANewOne)) }
    await phone.giveFaceID()
    if !arrivesDuringFaceID { await phone.reports(.unread(Self.withANewOne)) }
    #expect(phone.ids == [Self.new], "the new one is hidden")
    await phone.accept()
    #expect(phone.typing.requests == Self.reads(Self.old))
    await phone.macAnswers()
    #expect(phone.typing.requests == Self.reads(Self.old, Self.older))
    await phone.macAnswers()
    #expect(phone.typing.requests.count == 2)
    #expect(phone.ids == [Self.new])
    await phone.reports(.unread([Self.withANewOne[0]]))
    #expect(phone.ids == [Self.new])
    #expect(!phone.unread.hasProblem)
    #expect(phone.projects.unread.reads[phone.phone.studio.id]?.reads == [])
    #expect(phone.phone.biometrics.asked == 2, "asks for Face ID once for the app and once for all of them")
  }

  @Test
  func withMoreUnreadThanTheMacListsMarkAllMeansTheWholeWorktree() async throws {
    let phone = try NewsPhone()
    await phone.arrive(.unread(Self.shown, count: 12))
    await phone.markRead(nil)
    #expect(phone.unread.count == 0)
    await phone.giveFaceID()
    await phone.accept()
    #expect(phone.typing.requests == Self.reads(nil))
    await phone.macAnswers()
    #expect(phone.typing.requests.count == 1)
  }

  @Test
  func whenOneOfAllIsRefusedTheOthersStillGoAndThatOneComesBackWithTheReasonOnce() async throws {
    let phone = try await Self.waiting()
    await phone.giveFaceID()
    await phone.accept()
    await phone.macAnswers(NewsPhone.refused("Not this one."))
    #expect(phone.typing.requests == Self.reads(Self.old, Self.older), "the rest isn't sent")
    await phone.macAnswers()
    #expect(phone.ids == [], "one the Mac did mark read shows as unread again")
    await phone.reports(.unread([Self.shown[0]]))
    #expect(phone.ids == [Self.old])
    #expect(phone.unread.macs.first?.items.map(\.problem) == [nil])
    #expect(phone.unread.macs.first?.notes.map(\.problem) == ["Not this one."])
    await phone.reports(.unread([Self.withANewOne[0]]))
    #expect(!phone.unread.hasProblem, "the reason stays for a notification it isn't about")
    #expect(phone.typing.requests.count == 2)
  }

  @Test(arguments: [true, false])
  func whenTheConnectionEndsOrTypingLocksInTheMiddleOfAllTheRestIsNeverSent(locks: Bool) async throws {
    let phone = try await Self.waiting()
    await phone.giveFaceID()
    await phone.accept()
    await phone.macAnswers()
    if locks { await phone.phone.type(.lockTapped) }
    await phone.phone.after { phone.typing.end() }
    #expect(phone.ids == [])
    await phone.reports(.unread([Self.shown[1]]))
    #expect(phone.ids == [Self.older])
    #expect(phone.unread.macs.first?.notes.map(\.problem) == [TypingActionProblem.interrupted.errorDescription])
    await phone.unlock()
    #expect(phone.typing.requests == Self.reads(Self.old, Self.older), "sent again without a tap")
    #expect(phone.phone.problems == [])
  }

  @Test(.timeLimit(.minutes(2)))
  func swipingOneMarksOnlyThatOneRead() async throws {
    let app = try await HostedNewsPhone(
      .unread([
        MacNews.notification(Self.old, body: "Newer", at: 2), MacNews.notification(Self.older, body: "Older", at: 1),
      ]))
    try await app.tap("2 unread notifications")
    let row = try #require(await app.reader.finds { $0.contains("Older") }?.accessibilityLabel)
    #expect(await app.reader.performCustomAction("Mark as Read", of: row))
    await app.phone.phone.settle()
    #expect(await app.window.becomes { !app.reader.labels.contains { $0.contains("Older") } }, "\(app.reader.labels)")
    #expect(app.reader.labels.contains { $0.contains("Newer") })
    await app.phone.giveFaceID()
    await app.phone.accept()
    await app.phone.macAnswers()
    #expect(app.phone.typing.requests == Self.reads(Self.older))
    #expect(app.phone.ids == [Self.old])
  }
}
