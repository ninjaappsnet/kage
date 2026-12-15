import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct CloseTabTests {
  static let closeRequest = DeviceGateRequest.closeTab(
    worktreeID: "/app", tabID: UUID(uuidString: MacSnapshot.firstTab) ?? UUID())

  static func arrived() async throws -> TypingPhone {
    let phone = try TypingPhone()
    await phone.arrive()
    return phone
  }

  @Test(.timeLimit(.minutes(2)))
  func closeAsksFirstNamingTheTabAndSendsNothingNorAsksFaceIDBeforeTheConfirmation() async throws {
    let phone = try await Self.arrived()
    await phone.tap(.closeTapped(phone.firstTab))
    #expect(phone.alertTitle == "Close claude?")
    #expect(phone.alertMessage == "Closing ends this tab's session on Studio and stops everything running in it.")
    #expect(phone.alert?.buttons.map { String(state: $0.label) } == ["Close Tab", "Cancel"])
    #expect(phone.biometrics.asked == 1)
    #expect(phone.requests == [])
    await phone.dismissAlert()
    await phone.waitForConnections(.seconds(30))
    #expect(phone.alert == nil)
    #expect(phone.biometrics.asked == 1)
    #expect(phone.requests == [])
    #expect(phone.typing.connection == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func afterTheConfirmationFaceIDIsAskedThenTheTabIsClosedAndGoneFromTheNextSnapshot() async throws {
    let phone = try await Self.arrived()
    await phone.tap(.closeTapped(phone.firstTab))
    await phone.confirmClose(phone.firstTab)
    #expect(phone.biometrics.asked == 2)
    #expect(phone.requests == [])
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.requests == [])
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [Self.closeRequest])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(phone.alert == nil)
    await phone.refresh(studio: MacSnapshot.studio().removing(tab: MacSnapshot.firstTab))
    #expect(phone.listsTabs() == ["zsh"])
    #expect(phone.requests.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func closingTheTabOnScreenLeavesItButAnotherTabOpenMeanwhileStaysOpen() async throws {
    for other in [false, true] {
      let phone = try await Self.arrived()
      await phone.show(.first)
      await phone.tap(.closeTapped(phone.firstTab))
      await phone.confirmClose(phone.firstTab)
      await phone.after { phone.biometrics.succeed() }
      await phone.after { phone.typing.accept() }
      if other { await phone.show(.second) }
      await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
      #expect(phone.state.projects.openTab == (other ? phone.tab(.second) : nil), "other: \(other)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aCloseTheMacRefusesSaysWhyAndTheTabStaysListed() async throws {
    let phone = try await Self.arrived()
    await phone.tap(.closeTapped(phone.firstTab))
    await phone.confirmClose(phone.firstTab)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.answerRun(.success(.failed("Kage has no such tab.", status: 77))) }
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Couldn't Close Tab")
    #expect(phone.alertMessage == "Kage has no such tab.")
    #expect(phone.listsTabs() == ["claude", "zsh"])
    #expect(phone.requests.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func aTabThatLeftTheMacBeforeTheConfirmationSendsNothingAndSaysSo() async throws {
    let phone = try await Self.arrived()
    await phone.tap(.closeTapped(phone.firstTab))
    await phone.refresh(studio: MacSnapshot.studio().removing(tab: MacSnapshot.firstTab))
    await phone.confirmClose(phone.firstTab)
    #expect(phone.alert == nil, "the failure replaced the question in the step that cleared it")
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Couldn't Close Tab")
    #expect(phone.alertMessage == "This tab isn't on Studio any more.")
    #expect(phone.requests == [])
    #expect(phone.biometrics.asked == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func aSecondConfirmationWhileTheFirstRunsSendsNothingMore() async throws {
    let phone = try await Self.arrived()
    await phone.tap(.closeTapped(phone.firstTab))
    await phone.confirmClose(phone.firstTab)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    await phone.tap(.closeTapped(phone.firstTab))
    await phone.answerQuestion(toClose: phone.firstTab)
    #expect(phone.requests == [Self.closeRequest])
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(phone.requests == [Self.closeRequest])
  }
}
