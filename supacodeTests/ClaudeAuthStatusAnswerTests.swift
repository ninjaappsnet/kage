import Dependencies
import DependenciesTestSupport
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

@Suite(.dependencies { $0.shellClient = .live })
nonisolated struct ClaudeAuthStatusAnswerTests {
  private let account = ClaudeAccount(id: "work", name: "Work", configDirectoryPath: "/tmp/kage-made-up/work")
  private let noStatus = "`claude auth status --json` gave no login status"

  private func status(of claude: MadeUpClaude) async throws -> ClaudeAuthStatus {
    try await claude.runner.authStatus(as: account)
  }

  private func reason(of claude: MadeUpClaude) async -> String? {
    do {
      _ = try await status(of: claude)
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  @Test func aLoggedOutAnswerAtExitOneIsAStatus() async throws {
    let claude = try MadeUpClaude(standardOutput: MadeUpClaude.loggedOut, exit: 1)

    let status = try await status(of: claude)

    #expect(!status.loggedIn)
    #expect(status.authMethod == "none")
  }

  @Test func textOnStandardErrorDoesNotHideTheStatusOnStandardOutput() async throws {
    let claude = try MadeUpClaude(
      standardOutput: MadeUpClaude.loggedOut, standardError: "a warning", exit: 1)

    #expect(try await status(of: claude).loggedIn == false)
  }

  @Test func aLoggedInAnswerAtExitOneIsUsed() async throws {
    let claude = try MadeUpClaude(standardOutput: MadeUpClaude.loggedIn, exit: 1)

    let status = try await status(of: claude)

    #expect(status.loggedIn)
    #expect(status.email == "made-up@example.com")
  }

  @Test func aStatusAtExitZeroIsAStatus() async throws {
    let claude = try MadeUpClaude(standardOutput: MadeUpClaude.loggedIn, exit: 0)

    #expect(try await status(of: claude).loggedIn)
  }

  @Test func anOddFieldDoesNotLoseTheStatus() async throws {
    let claude = try MadeUpClaude(standardOutput: #"{"loggedIn": false, "orgName": 7}"#, exit: 1)

    #expect(try await status(of: claude).loggedIn == false)
  }

  @Test(arguments: ["{}", #"{"loggedIn": "false"}"#, #"{"loggedIn": null, "email": "made-up@example.com"}"#, "[]"])
  func jsonWithoutATrueOrFalseLoggedInIsAFailureThatDoesNotRepeatIt(json: String) async throws {
    let atExitZero = try MadeUpClaude(standardOutput: json, exit: 0)
    let atExitOne = try MadeUpClaude(standardOutput: json, exit: 1)

    #expect(await reason(of: atExitZero) == "\(noStatus).")
    #expect(await reason(of: atExitOne) == "\(noStatus) (exit 1).")
  }

  @Test func textInsteadOfAStatusIsAFailureWithThatReason() async throws {
    let claude = try MadeUpClaude(standardOutput: "error: unknown command 'auth'", exit: 1)

    #expect(await reason(of: claude) == "error: unknown command 'auth'")
  }

  @Test func textAtExitZeroIsAFailure() async throws {
    let claude = try MadeUpClaude(standardOutput: "Welcome", exit: 0)

    #expect(await reason(of: claude) == "\(noStatus).")
  }

  @Test func nothingIsAFailure() async throws {
    #expect(await reason(of: try MadeUpClaude(exit: 0)) == "\(noStatus).")
    #expect(await reason(of: try MadeUpClaude(exit: 1)) == "\(noStatus) (exit 1).")
  }

  @Test(arguments: [Int32(0), 1])
  func aStatusOnStandardErrorOnlyIsAFailureThatDoesNotRepeatIt(exit: Int32) async throws {
    let claude = try MadeUpClaude(standardError: MadeUpClaude.loggedOut, exit: exit)

    let reason = try #require(await reason(of: claude))

    #expect(reason.hasPrefix(noStatus))
    #expect(!reason.contains("loggedIn"))
  }

  @Test func aMissingClaudeIsAFailure() async {
    let runner = ClaudeCLIRunner(claude: URL(filePath: "/tmp/kage-made-up/no-claude-here"))

    await #expect(throws: ClaudeAccountsError.claudeNotFound) {
      _ = try await runner.authStatus(as: account)
    }
  }

  @Test func logoutStillFailsOnANonZeroExit() async throws {
    let claude = try MadeUpClaude(standardOutput: MadeUpClaude.loggedOut, exit: 1)
    let runner = claude.runner

    await #expect(throws: ClaudeAccountsError.self) {
      _ = try await runner.run(["auth", "logout"], as: account)
    }
  }
}
