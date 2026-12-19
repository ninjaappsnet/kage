import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension TypingLockFeatureTests {
  enum Loss: CaseIterable {
    case connectionGone
    case notReachable
    case attachEnded
    case attachFailed
    case attachRefused
    case attachNotOpened

    var keepsTheConnection: Bool { self != .connectionGone && self != .notReachable }

    var reason: String {
      switch self {
      case .connectionGone, .attachFailed: "The Mac closed the typing connection."
      case .attachEnded: "The session on the Mac ended."
      case .attachRefused, .attachNotOpened: "Kage has no such session, tab or pull request."
      case .notReachable: "Kage couldn't reach the Mac."
      }
    }
  }

  private func phone(after loss: Loss) async throws -> TypingPhone {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    guard loss != .notReachable else {
      await phone.after { phone.typing.refuse(KageSSHError.unreachable) }
      return phone
    }
    await phone.after { phone.typing.accept() }
    if loss != .attachNotOpened { await phone.after { phone.typing.openAttach() } }
    await phone.after {
      switch loss {
      case .connectionGone: phone.typing.end()
      case .attachEnded: phone.typing.endAttach(.ended)
      case .attachFailed: phone.typing.endAttach(.failed)
      case .attachRefused: phone.typing.endAttach(.refused(DeviceGateRefusal.unknownTarget.message))
      case .attachNotOpened:
        phone.typing.refuseAttach(
          SessionWatchProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.unknownTarget.message))
      case .notReachable: break
      }
    }
    return phone
  }

  @Test(arguments: Loss.allCases)
  func afterALossTypingIsPausedAndNotLockedAndTheAppNeverTriesAgainByItself(loss: Loss) async throws {
    let phone = try await phone(after: loss)
    #expect(phone.content == TypingContent(lock: .unlocked, rest: .paused, reason: loss.reason))
    #expect(phone.typing.isInUse == loss.keepsTheConnection)
    let attaches = phone.typing.attaches
    await phone.waitForConnections(.seconds(5))
    await phone.after { phone.view(phone.studio).answer(.success(MacSnapshot.studio().answer)) }
    await phone.after { phone.view(phone.studio).failChannel() }
    await phone.waitForConnections(.seconds(5))
    await phone.after { phone.view(phone.studio).answer(.success(MacSnapshot.studio().answer)) }
    await phone.after { phone.view(phone.studio).send(.screen("live again")) }
    #expect(phone.state.projects.macs[id: phone.studio.id].map(SessionContent.init)?.isLive == true)
    await phone.type(.used)
    await phone.show(.list)
    #expect(phone.typing.endpoints.count == 1 && phone.typing.attaches == attaches, "tried again without the user")
    #expect(phone.biometrics.asked == 1)
    #expect(phone.problems == [])
  }

  enum Use: CaseIterable {
    case key
    case resumeButton
    case action
    case anotherTab
  }

  @Test(arguments: Loss.allCases, Use.allCases)
  func theUserEndsAPause(after loss: Loss, by use: Use) async throws {
    let phone = try await phone(after: loss)
    let (endpoints, attaches) = (phone.typing.endpoints.count, phone.typing.attaches)
    switch use {
    case .key: await phone.press("lost")
    case .resumeButton: await phone.type(.typeTapped)
    case .action: await phone.type(.run(Self.closing(on: phone.studio)))
    case .anotherTab: await phone.show(.second)
    }
    #expect(phone.content.rest == nil)
    #expect(phone.typing.endpoints.count == endpoints + (loss.keepsTheConnection ? 0 : 1))
    await phone.openTyping()
    #expect(phone.typing.attaches == attaches + 1)
    #expect(phone.content == Self.ready)
    #expect(phone.typing.texts == [], "the key that ended the pause is kept")
    await phone.press("1")
    #expect(phone.typing.texts == ["1"])
    #expect(phone.typing.requests.count == (use == .action ? 1 : 0))
    #expect(phone.biometrics.asked == 1)
    #expect(phone.problems == [])
  }

  enum NoUse: CaseIterable {
    case heldKey
    case keyForAnotherSession
    case keyUnderACover
    case buttonUnderACover
  }

  @Test(arguments: NoUse.allCases, [true, false])
  func whatIsNotMeantForTheSessionNeitherEndsAPauseNorAsksForFaceID(_ use: NoUse, isLocked: Bool) async throws {
    let phone = try await phone(after: .connectionGone)
    if isLocked { await phone.type(.lockTapped) }
    let before = phone.content
    switch use {
    case .heldKey: await phone.holdOn("1")
    case .keyForAnotherSession:
      await phone.type(phone.made(.paste("1", pressesReturn: false), for: phone.target(.mini)))
    case .keyUnderACover:
      await phone.type(.coverChanged(true))
      await phone.press("1")
    case .buttonUnderACover:
      await phone.type(.coverChanged(true))
      await phone.type(.typeTapped)
    }
    #expect(phone.content == before && before.lock == (isLocked ? .locked : .unlocked))
    #expect(phone.biometrics.asked == 1)
    #expect(phone.typing.endpoints.count == 1)
  }

  @Test
  func aKeyPressedBeforeTypingWasLockedIsWrittenNowhereAndAsksForNothing() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let (early, held) = (phone.controls.press(), phone.controls.press())
    #expect(early.write(.paste("1", pressesReturn: false), false))
    await phone.type(.lockTapped)
    #expect(!early.write(.paste("2", pressesReturn: false), false))
    #expect(!held.write(.paste("2", pressesReturn: false), true))
    await phone.settle()
    #expect(phone.biometrics.asked == 1, "a key pressed before the lock asks for Face ID")
    await phone.after { phone.typing.end() }
    await phone.unlock()
    try #require(phone.content.isReady)
    #expect(!early.write(.paste("3", pressesReturn: false), false))
    #expect(!held.write(.paste("3", pressesReturn: false), true))
    #expect(phone.typing.texts == ["1"])
  }

  @Test
  func aHeldKeyWhoseFiveMinutesAreOverAsksForFaceIDOnlyOnce() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let held = phone.controls.press()
    phone.suspend(for: TypingPhone.fiveMinutes)
    #expect(!held.write(.paste("1", pressesReturn: false), true))
    await phone.settle()
    #expect(phone.biometrics.asked == 2)
    await phone.after { phone.biometrics.fail(.cancelled) }
    #expect(!held.write(.paste("1", pressesReturn: false), true))
    await phone.settle()
    #expect(phone.biometrics.asked == 2 && phone.content.lock == .locked)
  }

  @Test(arguments: [true, false])
  func aDeviceThatMayOnlyViewIsToldThatTypingIsOffForItOnThatMacWithATryAgain(isKeyKnown: Bool) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.mini)
    if isKeyKnown {
      await phone.after { phone.typing.accept() }
      await phone.after {
        phone.typing.refuseAttach(
          SessionWatchProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.needsTypingKey.message))
      }
    } else {
      await phone.after { phone.typing.refuse(KageSSHError.notAccepted) }
    }
    let reason =
      "Typing is off for this device on mini. To allow it, open Kage on that Mac and choose Settings → iPhone & iPad."
    #expect(phone.content == TypingContent(lock: .unlocked, rest: .refused, reason: reason))
    #expect(phone.biometrics.asked == 1, "Face ID is asked though it can't help")
    #expect(phone.typing.texts == [])
    #expect(phone.view(phone.mini).channels.count == 1)

    await phone.type(.typeTapped)
    #expect(phone.content.rest == nil)
    await phone.openTyping()
    #expect(phone.content == Self.ready, "allowed meanwhile, but Try Again doesn't help")
    await phone.show(.first)
    #expect(phone.content.reason == "Opening the session for typing…", "one Mac's reason is shown for another")
  }

  @Test
  func aMacWithAnOlderKageIsNamed() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.after { phone.typing.accept() }
    await phone.after {
      phone.typing.refuseAttach(
        SessionWatchProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.unknownAction.message))
    }
    #expect(
      phone.content
        == TypingContent(
          lock: .unlocked, rest: .refused, reason: "Update Kage on Studio to type from this device."))
  }

  @Test
  func whenTheAppsFaceIDSignsNoMoreTypingLocksQuietlyAndTheNextKeyAsks() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.after { phone.typing.refuse(KageSSHError.keyUnusable) }
    #expect(phone.content == TypingContent(lock: .locked), "says the key is unusable before its own Face ID was tried")
    #expect(phone.biometrics.asked == 1, "asks for nothing the user did")
    await phone.press("1")
    #expect(phone.biometrics.asked == 2)
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.passesUsed.last == phone.biometrics.passes.last)
    await phone.after { phone.typing.refuse(KageSSHError.keyUnusable) }
    #expect(phone.content == TypingContent(lock: .locked, reason: Self.keyUnusable))
    #expect(phone.biometrics.asked == 2)
    #expect(phone.problems == [])
  }

  @Test
  func whenTheAppsFaceIDSignsNoMoreAnActionAsksAtOnceButOnlyOnce() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    let action = Self.closing(on: phone.studio)
    await phone.type(.run(action))
    #expect(phone.biometrics.asked == 1 && phone.typing.endpoints.count == 1)
    await phone.after { phone.typing.refuse(KageSSHError.keyUnusable) }
    #expect(phone.biometrics.asked == 2, "the user waits for the action, and nothing asks")
    #expect(phone.answered.isEmpty)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.refuse(KageSSHError.keyUnusable) }
    #expect(phone.biometrics.asked == 2, "asks again and again for one action")
    #expect(phone.answered.map(\.action) == [action.id])
    #expect(phone.typing.requests == [])
    #expect(phone.content == TypingContent(lock: .locked, reason: Self.keyUnusable))
  }

  enum End: CaseIterable {
    case lockButton
    case fiveMinutes
    case signatureRefused
    case macRefused
    case connectionGone
    case sessionEnded
    case macForgotten
  }

  @Test(arguments: End.allCases)
  func typingNeverDropsTheFaceIDThatOpenedTheApp(_ end: End) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    let pass = try #require(phone.biometrics.passes.first)
    switch end {
    case .lockButton: await phone.type(.lockTapped)
    case .fiveMinutes: await phone.wait(TypingPhone.fiveMinutes)
    case .signatureRefused: await phone.after { phone.typing.refuse(KageSSHError.keyUnusable) }
    case .macRefused: await phone.after { phone.typing.refuse(KageSSHError.notAccepted) }
    case .connectionGone: await phone.after { phone.typing.refuse(KageSSHError.unreachable) }
    case .sessionEnded:
      await phone.openTyping()
      await phone.after { phone.typing.endAttach(.ended) }
    case .macForgotten:
      await phone.send(.projects(.forgetTapped(phone.studio.id)))
      await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    }
    #expect(!pass.isDropped)
    #expect(phone.state.lock.pass == pass)
    let mini = phone.view(phone.mini)
    let signed = phone.passesUsed.count
    await phone.after { mini.end() }
    await phone.waitForConnections(.seconds(1))
    #expect(phone.passesUsed.count == signed + 1 && phone.passesUsed.last == pass, "a view connection can't sign")
    await phone.connectViews(to: [phone.mini])
    #expect(phone.state.projects.macs[id: phone.mini.id]?.phase == .connected)
    await phone.send(.scenePhaseChanged(.background))
    #expect(pass.isDropped, "the app's lock keeps its Face ID")
  }

  @Test
  func typingDropsItsOwnFaceIDWhenItLocks() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    await phone.unlock()
    let (app, own) = (try #require(phone.biometrics.passes.first), try #require(phone.biometrics.passes.last))
    #expect(app != own && !own.isDropped)
    await phone.type(.lockTapped)
    #expect(own.isDropped && !app.isDropped)
  }
}
