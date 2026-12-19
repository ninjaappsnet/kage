import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct FitToScreenTests {
  private static let portrait = TerminalSize(rows: 41, columns: 48)
  private static let landscape = TerminalSize(rows: 15, columns: 97)

  private static func request(_ phone: TypingPhone, _ size: TerminalSize = portrait) -> DeviceGateRequest {
    .fit(session: phone.session(.first), rows: size.rows, columns: size.columns)
  }

  private static func ready() async throws -> TypingPhone {
    let phone = try TypingPhone()
    await phone.arriveReady()
    return phone
  }

  @Test
  func fittingGivesTheSessionOnScreenTheScreensSizeOnceAndTypesNothing() async throws {
    let phone = try await Self.ready()
    await phone.tap(.fitTapped(phone.firstTab, Self.portrait))
    #expect(phone.requests == [Self.request(phone)])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    await phone.waitForAlerts()
    #expect(phone.alert == nil)
    #expect(phone.typing.written == [])
    #expect(phone.content.isReady && phone.biometrics.asked == 1)
    for shown in [TypingPhone.Shown.second, .list, .first] { await phone.show(shown) }
    await phone.waitForConnections(.seconds(60))
    #expect(phone.requests.count == 1, "the size is sent again by itself")
    await phone.tap(.fitTapped(phone.firstTab, Self.landscape))
    #expect(phone.requests == [Self.request(phone), Self.request(phone, Self.landscape)])
    #expect(phone.problems == [])
  }

  @Test
  func openingTypingAndLockingSendNoSize() async throws {
    let phone = try await Self.ready()
    await phone.press("1")
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    await phone.unlock()
    await phone.press("2")
    #expect(phone.typing.texts == ["1", "2"])
    #expect(phone.requests == [])
  }

  @Test(arguments: [TypingPhone.Shown.second, .mini, .list])
  func fittingThatWaitsIsDroppedWithoutAWordWhenItsSessionIsLeft(next: TypingPhone.Shown) async throws {
    for isLocked in [true, false] {
      let phone = try TypingPhone()
      await phone.arrive()
      await phone.show(.first)
      if isLocked {
        await phone.type(.lockTapped)
        await phone.after { phone.typing.end() }
      }
      await phone.tap(.fitTapped(phone.firstTab, Self.portrait))
      #expect(phone.biometrics.isAsking == isLocked)
      await phone.show(next)
      await phone.after { phone.biometrics.succeed() }
      if next == .mini { await phone.after { phone.typing.end() } }
      await phone.openTyping()
      #expect(phone.requests == [], "a session that isn't on screen is resized")
      await phone.show(.first)
      if next == .mini { await phone.after { phone.typing.end() } }
      await phone.openTyping()
      await phone.waitForAlerts()
      #expect(phone.requests == [], "sent when the session came back")
      #expect(phone.alert == nil)
      #expect(phone.state.projects.tabs.pending.isEmpty)
      #expect(phone.problems == [])
    }
  }

  @Test
  func fittingThatWaitsIsDroppedWhenItsTabGetsAnotherSession() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await phone.tap(.fitTapped(phone.firstTab, Self.portrait))
    await phone.replaceFirstSession()
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [])
  }

  @Test
  func whileTypingIsLockedFittingAsksForFaceIDFirst() async throws {
    let phone = try await Self.ready()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    await phone.tap(.fitTapped(phone.firstTab, Self.portrait))
    #expect(phone.biometrics.asked == 2)
    #expect(phone.requests == [])
    await phone.after { phone.biometrics.succeed() }
    await phone.openTyping()
    #expect(phone.requests == [Self.request(phone)])
    #expect(phone.content.isReady)
  }

  @Test(arguments: [
    (DeviceGateRefusal.sessionTooOld, DeviceGateRefusal.sessionTooOld.message),
    (.unknownAction, "Update Kage on Studio to change a session's size from this device."),
  ])
  func whatTheMacSaysWhenItDoesNotFitTheSessionIsShown(refusal: DeviceGateRefusal, says: String) async throws {
    let phone = try await Self.ready()
    await phone.tap(.fitTapped(phone.firstTab, Self.portrait))
    await phone.after { phone.typing.answerRun(.success(.failed(refusal.message, status: 77))) }
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Couldn't Fit to This Screen")
    #expect(phone.alertMessage == says)
    #expect(phone.content.isReady)
  }

  @Test
  func aFailureIsNotShownOverAnotherTab() async throws {
    let phone = try await Self.ready()
    await phone.tap(.fitTapped(phone.firstTab, Self.portrait))
    await phone.show(.second)
    await phone.after { phone.typing.answerRun(.success(.failed("No."))) }
    await phone.waitForAlerts()
    #expect(phone.alert == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func theMenuOfTheSessionFitsItToTheRoomTheScreenHas() async throws {
    let typing = try await HostedTyping()
    let phone = typing.phone
    let reader = AccessibilityClient(typing.window)
    let area = try #require(typing.window.first(TerminalScrollView.self))
    _ = try #require(await reader.finds("Tab Options"), "\(reader.labels)")
    let item = try #require(await reader.barMenuItem("Fit to This Screen", inMenuOf: "Tab Options"))
    #expect(!item.attributes.contains(.disabled))
    item.performWithSender(nil, target: nil)
    #expect(await typing.window.becomes { !phone.requests.isEmpty })
    let size = TerminalSize(filling: area.bounds.size, area.traitCollection)
    #expect(phone.requests == [Self.request(phone, size)])
    #expect(typing.written == [])
  }
}
