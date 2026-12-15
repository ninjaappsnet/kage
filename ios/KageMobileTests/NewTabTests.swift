import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct NewTabTests {
  static let accounts = [MacSnapshot.work, MacSnapshot.personal]

  private static func deviceKind(_ kind: NewTabKind) -> DeviceNewTab {
    switch kind {
    case .shell: .shell
    case .claude: .claude
    case .claudeAccount(let id): .claudeAccount(id)
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [NewTabKind.shell, .claude, .claudeAccount("personal")])
  func eachKindOfNewTabAsksFaceIDFirstThenOpensThatTabInThatWorktreeOverTheTypingConnection(
    kind: NewTabKind
  ) async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio().with(accounts: Self.accounts))
    #expect(phone.biometrics.asked == 1)
    await phone.tapNewTab(kind)
    #expect(phone.biometrics.asked == 2)
    #expect(phone.requests == [], "sent before Face ID")
    await phone.after { phone.biometrics.succeed() }
    #expect(phone.requests == [])
    await phone.after { phone.typing.accept() }
    let request = try #require(phone.requests.first)
    guard case .newTab(let worktree, _, let sent) = request else {
      Issue.record("sent \(request)")
      return
    }
    #expect(worktree == "/app")
    #expect(sent == Self.deviceKind(kind))
    #expect(phone.requests.count == 1)
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(phone.alert == nil)
    #expect(phone.problems == [])
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["/app", "/app-feature"])
  func aNewTabIsOpenedInTheWorktreeThatWasChosenOfTwoInOneProject(chosen: String) async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio().adding(worktree: "/app-feature", name: "feature"))
    await phone.tap(.newTapped(phone.studio.id, worktree: chosen, .shell))
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    guard case .newTab(let worktree, _, _)? = phone.requests.first else {
      Issue.record("sent \(phone.requests)")
      return
    }
    #expect(worktree == chosen)
  }

  @Test(.timeLimit(.minutes(2)))
  func theNewTabIsInTheListOnlyAfterASnapshotHasItAndIsNeverOpenedByItself() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.tapNewTab(.shell)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    guard case .newTab(_, let tab, _)? = phone.requests.first else {
      Issue.record("nothing was sent")
      return
    }
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(phone.listsTabs() == ["claude", "zsh"], "listed before a snapshot has it")
    #expect(phone.state.projects.openTab == nil)
    #expect(phone.view(phone.studio).channels.isEmpty)

    await phone.refresh(studio: MacSnapshot.studio().adding(tab: tab.uuidString, title: "shell"))
    #expect(phone.listsTabs() == ["claude", "zsh", "shell"])
    #expect(phone.state.projects.openTab == nil, "opened by itself")
    #expect(phone.view(phone.studio).channels.isEmpty, "watched by itself")
    #expect(phone.requests.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func aNewTabTheMacRefusesSaysSoInWordsAndSendsNothingMore() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.tapNewTab(.claude)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    await phone.after {
      phone.typing.answerRun(.success(.failed("Kage has no such session, tab or pull request.", status: 77)))
    }
    #expect(phone.alertTitle == "Couldn't Open a New Tab")
    #expect(phone.alertMessage == "Kage has no such session, tab or pull request.")
    await phone.waitForConnections(.seconds(60))
    #expect(phone.requests.count == 1, "asked again without a tap")
  }

  @Test(.timeLimit(.minutes(2)))
  func aNewTabWhoseAnswerNeverCameBecauseTheConnectionClosedSaysItMayHaveBeenDone() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio())
    await phone.tapNewTab(.shell)
    await phone.after { phone.biometrics.succeed() }
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.end() }
    #expect(phone.alertTitle == "Couldn't Open a New Tab")
    #expect(phone.alertMessage == TypingActionProblem.interrupted.errorDescription)
    #expect(phone.requests.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func aWorktreeOrAccountThatLeftTheSnapshotSendsNothingAndSaysSo() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio().with(accounts: Self.accounts))
    await phone.send(.projects(.tabs(.newTapped(phone.studio.id, worktree: "/gone", .shell))))
    #expect(phone.alertTitle == "Couldn't Open a New Tab")
    #expect(phone.alertMessage == "This worktree isn't on Studio any more.")
    await phone.dismissAlert()
    await phone.tapNewTab(.claudeAccount("ghost"))
    await phone.waitForAlerts()
    #expect(phone.alertMessage == "That Claude account isn't on Studio any more.")
    #expect(phone.biometrics.asked == 1)
    #expect(phone.requests == [])
  }

  @Test(.timeLimit(.minutes(2)))
  func nothingIsAskedOrSentUntilAnItemIsTapped() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: MacSnapshot.studio().with(accounts: Self.accounts))
    await phone.waitForConnections(.seconds(30))
    #expect(phone.biometrics.asked == 1)
    #expect(phone.requests == [])
    #expect(phone.typing.connection == nil)
  }

  @Test
  func theMenuOffersShellAndClaudeAndAnAccountEachOnlyFromTwoAccounts() {
    let shellAndClaude = ["Shell", "Claude"]
    #expect(NewTabMenuContent(accounts: nil).items.map(\.title) == shellAndClaude)
    #expect(NewTabMenuContent(accounts: []).items.map(\.title) == shellAndClaude)
    #expect(NewTabMenuContent(accounts: [MacSnapshot.work]).items.map(\.title) == shellAndClaude)
    let two = NewTabMenuContent(accounts: Self.accounts)
    #expect(two.items.map(\.title) == shellAndClaude + ["Claude as Work", "Claude as Personal"])
    #expect(two.items.map(\.kind) == [.shell, .claude, .claudeAccount("work"), .claudeAccount("personal")])
    #expect(Set(two.items.map(\.id)).count == 4)
  }
}
