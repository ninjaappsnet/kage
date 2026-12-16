import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct TypingTargetTests {
  private nonisolated static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
  private static let photo = ChosenImage { png }

  private func written(_ text: String, _ shown: TypingPhone.Shown, _ phone: TypingPhone) -> ScriptedTyping.Written {
    .init(session: phone.session(shown), mac: phone.mac(shown).endpoint, text: text)
  }

  private func unlocked(on shown: TypingPhone.Shown = .first) async throws -> TypingPhone {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(shown)
    await phone.unlock()
    try #require(phone.content.isReady)
    return phone
  }

  @Test
  func afterSwitchingInputReachesOnlyTheSessionNowShown() async throws {
    let phone = try await unlocked()
    await phone.press("a")
    await phone.show(.second)
    await phone.press("while it opens")
    await phone.after { phone.typing.openAttach() }
    await phone.press("b")
    await phone.show(.first)
    await phone.after { phone.typing.openAttach() }
    await phone.press("c")
    #expect(
      phone.typing.written == [written("a", .first, phone), written("b", .second, phone), written("c", .first, phone)])
    #expect(phone.problems == [])
  }

  @Test
  func aPasteMadeJustBeforeSwitchingReachesTheSessionItWasMadeFor() async throws {
    let phone = try await unlocked()
    phone.store.send(.projects(.typing(phone.made(.paste("before", pressesReturn: true)))))
    phone.store.send(.projects(.tabOpened(phone.tab(.second))))
    phone.store.send(.projects(.typing(phone.made(.paste("after", pressesReturn: true)))))
    #expect(phone.typing.written == [written("before\r", .first, phone)], "the paste waits for a later step")
    await phone.settle()
    await phone.after { phone.view(phone.studio).send(.screen("second")) }
    await phone.after { phone.typing.openAttach() }
    #expect(phone.typing.written == [written("before\r", .first, phone)])
  }

  @Test(arguments: [TypingPhone.Shown.second, .mini, .list])
  func aPhotoStillBeingSentIsNotPastedAnywhereElse(next: TypingPhone.Shown) async throws {
    let phone = try await unlocked()
    await phone.choosePhotos([Self.photo])
    #expect(phone.typing.uploads.map(\.format) == [.png])
    #expect(phone.content.reason == "Sending a photo…")
    await phone.show(next)
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-1.png")) }
    if next == .mini { await phone.after { phone.typing.end() } }
    if next != .list { await phone.openTyping() }
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-1.png")) }
    if next != .list { #expect(phone.content.reason == "A photo wasn't pasted: its session was left first.") }
    await phone.show(.first)
    if next == .mini { await phone.after { phone.typing.end() } }
    await phone.openTyping()
    await phone.press("x")
    #expect(phone.typing.written == [written("x", .first, phone)])
    #expect(phone.content.reason == nil, "a reason stays though typing went on")
    #expect(phone.problems == [])
  }

  @Test
  func aPhotoWhoseDataIsStillBeingReadStaysWithTheSessionItWasChosenFor() async throws {
    let phone = try await unlocked()
    let (reads, read) = AsyncStream<Void>.makeStream()
    let slow = ChosenImage {
      for await _ in reads { break }
      return Self.png
    }
    await phone.choosePhotos([slow])
    await phone.show(.second)
    await phone.after { phone.typing.openAttach() }
    await phone.after { read.yield() }
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-1.png")) }
    #expect(phone.typing.written == [])
    #expect(phone.content.isReady)
  }

  @Test
  func aPhotoChosenForASessionItsTabNoLongerRunsIsDroppedWithTheReason() async throws {
    let phone = try await unlocked()
    let choose = phone.controls.pickPhotos()
    await phone.replaceFirstSession()
    try #require(phone.content.isReady)
    await phone.after { choose([Self.photo]) }
    #expect(phone.typing.uploads == [])
    #expect(phone.content.reason == "A photo wasn't sent: its session was left first.")
    #expect(phone.content.isReady)
    await phone.choosePhotos([Self.photo])
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-1.png")) }
    #expect(phone.typing.written.map(\.session) == [TypingPhone.replacedSession])
    #expect(phone.content.reason == nil)
    #expect(phone.problems == [])
  }

  @Test
  func whatWasMadeForASessionItsTabNoLongerRunsIsDroppedAndADraftStays() async throws {
    let phone = try await unlocked()
    let controls = phone.controls
    await phone.replaceFirstSession()
    try #require(phone.content.isReady)
    #expect(!controls.input(.key(TerminalKey(.enter))))
    var draft = "kept"
    controls.send(&draft, pressesReturn: true)
    #expect(draft == "kept")
    #expect(phone.typing.written == [])
    #expect(phone.controls.input(.key(TerminalKey(.enter))))
  }

  @Test
  func aPhotoThatArrivesLateIsNotPastedAmongThoseOfTheSessionNowShown() async throws {
    let phone = try await unlocked()
    await phone.choosePhotos([Self.photo])
    let first = try #require(phone.typingState.attach?.number)
    await phone.show(.second)
    await phone.after { phone.typing.openAttach() }
    await phone.choosePhotos([Self.photo])
    await phone.type(
      .photoAnswered(TypingLockFeature.PhotoAnswer(attach: first, path: .success("/tmp/kage/device-1.png"))))
    #expect(phone.typing.written == [])
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-2.png")) }
    #expect(phone.typing.written == [written("/tmp/kage/device-2.png", .second, phone)])
  }

  @Test
  func photosArriveInOrderWithASpaceBetweenThem() async throws {
    let phone = try await unlocked()
    await phone.choosePhotos([Self.photo, ChosenImage { Self.png }])
    #expect(phone.content.reason == "Sending 2 photos…")
    #expect(phone.typing.uploads.count == 1)
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-1.png")) }
    #expect(phone.content.reason == "Sending a photo…")
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-2.png")) }
    #expect(phone.typing.texts == ["/tmp/kage/device-1.png", " ", "/tmp/kage/device-2.png"])
    #expect(phone.content == TypingContent(lock: .unlocked, isReady: true, reason: nil))
  }

  @Test
  func aPhotoThatArrivesWhileTheScreenIsNotLiveIsNotPastedLater() async throws {
    let phone = try await unlocked()
    await phone.choosePhotos([Self.photo])
    await phone.after { phone.view(phone.studio).failChannel() }
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-1.png")) }
    #expect(phone.content.reason == "The photo is on the Mac but wasn't pasted: the screen wasn't live.")
    await phone.waitForConnections(.seconds(10))
    await phone.after { phone.view(phone.studio).answer(.success(MacSnapshot.studio().answer)) }
    await phone.after { phone.view(phone.studio).send(.screen("question")) }
    #expect(phone.content.isReady)
    #expect(phone.typing.texts == [])
  }

  @Test(arguments: [
    (
      SessionWatchProblem.refused(exitStatus: 77, reason: "This key can only view.") as any Error,
      "This key can only view."
    ),
    (ImageSendProblem.tooLarge, "This image is over 25 MB, the most Kage can send."),
    (KageSSHError.noAnswer, "The Mac didn't finish answering in time."),
  ])
  func aPhotoTheMacDoesNotTakeSaysWhyAndTypingGoesOn(error: any Error, reason: String) async throws {
    let phone = try await unlocked()
    await phone.choosePhotos([Self.photo])
    await phone.after { phone.typing.answerUpload(.failure(error)) }
    #expect(phone.content == TypingContent(lock: .unlocked, isReady: true, reason: reason))
    await phone.press("1")
    #expect(phone.typing.texts == ["1"])
    #expect(phone.content.reason == nil)
  }

  @Test
  func whatIsNotAPhotoOrCannotBeReadIsRefusedBeforeItIsSent() async throws {
    let phone = try await unlocked()
    await phone.choosePhotos([ChosenImage { Data("text".utf8) }])
    #expect(phone.content.reason == "Kage can only send PNG, JPEG, HEIC, GIF and WebP images.")
    await phone.choosePhotos([ChosenImage { throw ChosenImage.Unreadable() }])
    #expect(phone.content.reason == "This photo couldn't be read.")
    #expect(phone.typing.uploads == [])
    #expect(phone.typing.texts == [])
  }

  @Test
  func photosChosenWhileTypingIsLockedAreNotSent() async throws {
    let phone = try await unlocked()
    await phone.type(.lockTapped)
    await phone.choosePhotos([Self.photo])
    #expect(phone.typing.uploads == [])
    await phone.after { phone.typing.end() }
    await phone.unlock()
    #expect(phone.typing.uploads == [])
    #expect(phone.typing.texts == [])
  }

  @Test
  func sessionsWithOneNameOnTwoMacsAreNotMixedUp() async throws {
    let phone = try TypingPhone()
    await phone.send(.scenePhaseChanged(.active))
    await phone.after { phone.biometrics.succeed() }
    for mac in [phone.studio, phone.mini] {
      await phone.after { phone.view(mac).accept() }
      await phone.after { phone.view(mac).answer(.success(MacSnapshot.studio().answer)) }
    }
    await phone.show(.first)
    await phone.unlock()
    await phone.choosePhotos([Self.photo])
    await phone.send(
      .projects(.tabOpened(ProjectsFeature.OpenTab(mac: phone.mini.id, tab: MacSnapshot.firstTab))))
    await phone.after { phone.view(phone.mini).send(.screen("question")) }
    await phone.press("early")
    await phone.after { phone.typing.end() }
    await phone.openTyping()
    await phone.press("1")
    #expect(phone.typing.written == [.init(session: phone.session(.first), mac: phone.mini.endpoint, text: "1")])
    #expect(phone.problems == [])
  }
}
