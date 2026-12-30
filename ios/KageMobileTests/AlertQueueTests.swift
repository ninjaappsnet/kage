import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct AlertQueueTests {
  @Test(.timeLimit(.minutes(2)))
  func aFailureReportedInTheStepThatClearsAQuestionIsShownOnlyAfterTheQuestionHasBeenGoneForAWhile() async throws {
    let studio = MacSnapshot.studio()
    let phone = try TypingPhone()
    let tab = phone.firstTab
    await phone.arrive(studio: studio)
    await phone.tap(.closeTapped(tab))
    #expect(phone.alertTitle == "Close claude?")
    await phone.refresh(studio: studio.removing(tab: tab.tab))
    await phone.confirmClose(tab)
    #expect(phone.alert == nil, "the failure replaced the question in the step that cleared it")
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Couldn't Close Tab")
    #expect(phone.alertMessage == "This tab isn't on Studio any more.")
    await phone.dismissAlert()
    #expect(phone.alert == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func anAlertThatComesSoonAfterAnotherWentAwayWaitsForTheGapToo() async throws {
    let phone = try TypingPhone()
    let tab = phone.firstTab
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.tap(.closeTapped(tab))
    await phone.confirmClose(tab)
    #expect(phone.alert == nil)
    await phone.tap(.newTapped(phone.studio.id, worktree: "/gone", .shell))
    #expect(phone.alert == nil, "shown while the question was still going away")
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Couldn't Open a New Tab")
    await phone.dismissAlert()
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    #expect(phone.alert == nil, "shown while the failure was still going away")
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Forget Studio?")
  }

  @Test(.timeLimit(.minutes(2)))
  func everyFailureThatWaitsBehindAnAlertIsShownInTheOrderItCameEachAfterTheOneBeforeWasDismissed() async throws {
    let studio = MacSnapshot.studio()
    let phone = try TypingPhone()
    let tab = phone.firstTab
    await phone.arrive(studio: studio)
    await phone.tap(.closeTapped(tab))
    await phone.tap(.newTapped(phone.studio.id, worktree: "/gone", .shell))
    await phone.tap(.newTapped(phone.studio.id, worktree: "/gone too", .claude))
    #expect(phone.alertTitle == "Close claude?", "the question was pushed aside")
    await phone.dismissAlert()
    #expect(phone.alert == nil)
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Couldn't Open a New Tab")
    await phone.dismissAlert()
    #expect(phone.alert == nil, "the next failure replaced the one dismissed")
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Couldn't Open a New Tab")
    await phone.dismissAlert()
    await phone.waitForAlerts()
    #expect(phone.alert == nil)
    #expect(phone.requests == [])
  }

  @Test(.timeLimit(.minutes(2)))
  func anAlertAskedWhileNothingIsOnScreenIsShownAtOnce() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    #expect(phone.alertTitle == "Forget Studio?")
  }

  @Test(.timeLimit(.minutes(2)))
  func aQuestionTheAppTakesBackWhenTheScreenIsLeftLetsTheAlertBehindItThrough() async throws {
    let phone = try TypingPhone()
    let tab = phone.firstTab
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.tap(.closeTapped(tab))
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    #expect(phone.alertTitle == "Close claude?")
    await phone.send(.projects(.onScreenChanged(false)))
    #expect(phone.alert == nil, "the question about a tab stayed after the screen was left")
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Forget Studio?")
  }

  @Test(.timeLimit(.minutes(2)))
  func aQuestionAboutATabOfAForgottenMacIsTakenBack() async throws {
    let phone = try TypingPhone()
    let tab = phone.firstTab
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.tap(.closeTapped(tab))
    await phone.send(.projects(.forgetFinished(phone.studio.id, .success(()))))
    #expect(phone.alert == nil, "the question about a tab of a forgotten Mac stayed")
    await phone.waitForAlerts()
    #expect(phone.alert == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func pairingAnotherMacClosesItsSheetAndTheAlertOverItIsShownByTheAppAgain() async throws {
    let phone = try TypingPhone()
    let invite = PairingMac("laptop").opensAWindow(until: TypingPhone.start.addingTimeInterval(300))
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.send(.projects(.addMacTapped))
    await phone.send(.pairing(.inviteScanned(invite.text)))
    await phone.waitForAlerts()
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    #expect(phone.alertTitle == "Forget Studio?")
    #expect(phone.state.shownAlert == nil, "shown behind the sheet")
    await phone.send(.macStored(invite: invite.id, .success(.studio("laptop")), .studio()))
    #expect(phone.state.shownAlert == nil, "shown while the sheet was still going away")
    await phone.waitForAlerts()
    #expect(phone.state.shownAlert.map { String(state: $0.title) } == "Forget Studio?")
  }

  @Test(.timeLimit(.minutes(2)))
  func forgettingTheLastMacWhileAnotherIsAddedLeavesTheAlertToTheApp() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.send(.projects(.addMacTapped))
    await phone.waitForAlerts()
    await phone.send(.projects(.forgetFinished(phone.studio.id, .failure(CancellationError()))))
    await phone.send(.projects(.forgetFinished(phone.studio.id, .success(()))))
    await phone.send(.projects(.forgetFinished(phone.mini.id, .success(()))))
    await phone.waitForAlerts()
    #expect(phone.state.root == .pairing)
    #expect(phone.state.shownAlert.map { String(state: $0.title) } == "Couldn't Forget Studio")
  }

  @Test
  func theQueueIsTheOnlyPlaceThatSetsTheAlertOfTheProjectsList() throws {
    let kit = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "KageMobileKit")
    let files = try #require(FileManager.default.enumerator(at: kit, includingPropertiesForKeys: nil))
    var setters: [String] = []
    for case let file as URL in files
    where file.pathExtension == "swift" && file.lastPathComponent != "AlertQueue.swift" {
      let source = try String(contentsOf: file, encoding: .utf8)
      for (number, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
      where line.contains("state.alert =") || line.contains("\\.alert =") || line.contains("$0.alert =") {
        setters.append("\(file.lastPathComponent):\(number + 1)")
      }
    }
    #expect(setters == [], "set the alert without the queue: use ask, report or takeBackQuestions")
  }
}
