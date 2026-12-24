import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

nonisolated enum ClaudeAccountsError: LocalizedError, Equatable {
  case claudeNotFound
  case commandFailed(String)

  var errorDescription: String? {
    switch self {
    case .claudeNotFound:
      "Kage couldn't find the claude command. Install Claude Code, or make sure your shell's PATH includes it."
    case .commandFailed(let message):
      message
    }
  }
}

/// Everything the Claude Accounts feature does outside the reducer: running the
/// `claude` CLI as a given account, preparing account directories, and reading
/// MCP server state.
nonisolated struct ClaudeAccountsClient: Sendable {
  var authStatus: @Sendable (ClaudeAccount) async throws -> ClaudeAuthStatus
  /// Starts `claude auth login` for the account, replacing any login in flight.
  var startLogin: @Sendable (ClaudeAccount) async throws -> AsyncStream<ClaudeLoginSession.Event>
  /// Writes a line (the pasted code) to the running login's stdin.
  var sendLoginInput: @Sendable (String) async -> Void
  var cancelLogin: @Sendable () async -> Void
  var logout: @Sendable (ClaudeAccount) async throws -> Void
  var prepareDirectory: @Sendable (URL) async throws -> ClaudeAccountLayout.Report
  var readMCPServers: @Sendable (ClaudeAccount) async throws -> ClaudeMCPServerSync.Servers
  var applyMCPOperations: @Sendable (ClaudeAccount, [ClaudeMCPServerSync.Operation]) async throws -> Void
  /// Plan usage for the account's stored login; see `ClaudeCredentials.fetchUsage`.
  var usage: @Sendable (ClaudeAccount) async throws -> ClaudeUsage
  /// Has Claude Code renew the account's expired access token; see `ClaudeAccessTokenRenewal`.
  var renewAccessToken: @Sendable (ClaudeAccount) async throws -> Void
}

nonisolated extension ClaudeAccountsClient: DependencyKey {
  static let liveValue: Self = {
    let runner = ClaudeCLIRunner()
    let logins = ActiveLogin()
    return Self(
      authStatus: { account in
        try await runner.authStatus(as: account)
      },
      startLogin: { account in
        let session = try ClaudeLoginSession.launch(executableURL: try await runner.executableURL(), account: account)
        await logins.replace(with: session)
        return session.events
      },
      sendLoginInput: { line in await logins.send(line) },
      cancelLogin: { await logins.cancel() },
      logout: { account in
        _ = try await runner.run(["auth", "logout"], as: account)
      },
      prepareDirectory: { directory in
        try ClaudeAccountLayout().prepare(accountDirectory: directory)
      },
      readMCPServers: { account in
        try ClaudeMCPServerSync.readServers(globalStateURL: account.globalStateURL())
      },
      applyMCPOperations: { account, operations in
        // Through the CLI, not by editing `.claude.json`: a running session rewrites
        // that file, and the CLI owns its locking and format.
        for operation in operations {
          switch operation.kind {
          case .remove:
            _ = try await runner.run(["mcp", "remove", "--scope", "user", operation.serverName], as: account)
          case .upsert(let configuration):
            if try ClaudeMCPServerSync.readServers(globalStateURL: account.globalStateURL())[operation.serverName]
              != nil
            {
              _ = try await runner.run(["mcp", "remove", "--scope", "user", operation.serverName], as: account)
            }
            let json = try ClaudeMCPServerSync.encodedConfiguration(configuration)
            _ = try await runner.run(
              ["mcp", "add-json", "--scope", "user", operation.serverName, json], as: account)
          }
        }
      },
      usage: { account in
        try await ClaudeCredentials.fetchUsage(for: account)
      },
      renewAccessToken: { account in
        try await runner.run(
          ClaudeAccessTokenRenewal.arguments, as: account, timeout: ClaudeAccessTokenRenewal.timeLimit)
      }
    )
  }()

  static let testValue = Self(
    authStatus: { _ in ClaudeAuthStatus(loggedIn: false) },
    startLogin: { _ in throw ClaudeAccountsError.claudeNotFound },
    sendLoginInput: { _ in },
    cancelLogin: {},
    logout: { _ in },
    prepareDirectory: { _ in ClaudeAccountLayout.Report() },
    readMCPServers: { _ in [:] },
    applyMCPOperations: { _, _ in },
    usage: { _ in throw ClaudeUsageError.notLoggedIn },
    renewAccessToken: { _ in }
  )
}

/// The one login the Settings sheet can drive at a time.
actor ActiveLogin {
  private var session: ClaudeLoginSession?

  func replace(with session: ClaudeLoginSession) {
    self.session?.cancel()
    self.session = session
  }

  func send(_ line: String) {
    session?.send(line)
  }

  func cancel() {
    session?.cancel()
    session = nil
  }
}

/// Runs `claude` through the user's login shell so the PATH their terminal sees
/// applies, with `CLAUDE_CONFIG_DIR` set (or unset, for the main account) by `env`
/// after the rc files ran, so an rc that exports its own value can't win.
actor ClaudeCLIRunner {
  private var cachedExecutableURL: URL?
  private let claude: URL?

  init(claude: URL? = nil) {
    self.claude = claude
  }

  func executableURL() async throws -> URL {
    if let claude {
      guard FileManager.default.isExecutableFile(atPath: claude.path) else { throw ClaudeAccountsError.claudeNotFound }
      return claude
    }
    if let cachedExecutableURL, FileManager.default.isExecutableFile(atPath: cachedExecutableURL.path) {
      return cachedExecutableURL
    }
    @Dependency(\.shellClient) var shell
    let which = URL(fileURLWithPath: "/usr/bin/which")
    let located = try? await shell.runLogin(which, ["claude"], nil, log: false).stdout
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let fallbacks = ForgeCLIExecutableResolver.defaultFallbackExecutableURLs(executableName: "claude")
    let candidates = [located].compactMap { $0 }.filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0) } + fallbacks
    guard let url = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
      throw ClaudeAccountsError.claudeNotFound
    }
    cachedExecutableURL = url
    return url
  }

  /// Waits for `process` to finish, terminating it once `timeout` passes.
  static func drain(
    _ process: StreamingShellProcess,
    timeout: Duration,
    clock: any Clock<Duration>
  ) async throws {
    let timedOut = LockIsolated(false)
    let watchdog = Task {
      try await clock.sleep(for: timeout)
      timedOut.setValue(true)
      process.terminate()
    }
    defer { watchdog.cancel() }
    do {
      for try await event in process.events {
        if case .finished = event { return }
      }
    } catch  where timedOut.value {
      throw ClaudeAccountsError.commandFailed("claude ran longer than \(timeout) and was stopped.")
    }
    if timedOut.value {
      throw ClaudeAccountsError.commandFailed("claude ran longer than \(timeout) and was stopped.")
    }
  }

  /// Runs a command whose output doesn't matter, stopping it after `timeout`.
  func run(_ arguments: [String], as account: ClaudeAccount, timeout: Duration) async throws {
    let executable = try await executableURL()
    @Dependency(\.shellClient) var shell
    @Dependency(\.continuousClock) var clock
    let process = shell.runLoginProcess(
      URL(fileURLWithPath: "/usr/bin/env"),
      Self.assignment(for: account) + [executable.path] + arguments,
      nil,
      log: false
    )
    try await Self.drain(process, timeout: timeout, clock: clock)
  }

  private static func assignment(for account: ClaudeAccount) -> [String] {
    let variable = ClaudeAccount.configDirectoryVariable
    return account.configDirectoryPath.map { ["\(variable)=\($0)"] } ?? ["-u", variable]
  }

  /// The status is read from what `claude` says, not from its exit code: it exits 1 for a logged-out account.
  func authStatus(as account: ClaudeAccount) async throws -> ClaudeAuthStatus {
    let noStatus = "`claude auth status --json` gave no login status"
    do {
      let output = try await output(of: ["auth", "status", "--json"], as: account)
      guard let status = try? ClaudeAuthStatus.decode(output) else {
        throw ClaudeAccountsError.commandFailed("\(noStatus).")
      }
      return status
    } catch let error as ShellClientError {
      if let status = try? ClaudeAuthStatus.decode(error.stdout) { return status }
      let message = Self.message(of: error).flatMap { Self.looksLikeJSON($0) ? nil : $0 }
      throw ClaudeAccountsError.commandFailed(message ?? "\(noStatus) (exit \(error.exitCode)).")
    }
  }

  func run(_ arguments: [String], as account: ClaudeAccount) async throws -> String {
    do {
      return try await output(of: arguments, as: account)
    } catch let error as ShellClientError {
      throw ClaudeAccountsError.commandFailed(
        Self.message(of: error) ?? "claude \(arguments.joined(separator: " ")) failed.")
    }
  }

  private func output(of arguments: [String], as account: ClaudeAccount) async throws -> String {
    let executable = try await executableURL()
    @Dependency(\.shellClient) var shell
    return try await shell.runLogin(
      URL(fileURLWithPath: "/usr/bin/env"),
      Self.assignment(for: account) + [executable.path] + arguments,
      nil,
      log: false
    ).stdout
  }

  private static func message(of error: ShellClientError) -> String? {
    [error.stderr, error.stdout]
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .first { !$0.isEmpty }
  }

  private static func looksLikeJSON(_ text: String) -> Bool {
    text.hasPrefix("{") || text.hasPrefix("[")
  }
}
