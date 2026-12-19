import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct ClaudeProcessTests {
  private static let session = DeviceGateHost.session
  private static let surface = String(session.dropFirst("supa-".count)).uppercased()
  private static let tab: dev_t = 7
  private static let daemon: pid_t = 10
  private static let shell: pid_t = 11

  private struct Row {
    var pid: pid_t
    var parent = ClaudeProcessTests.shell
    var terminal: dev_t? = ClaudeProcessTests.tab
    var user: uid_t = 501
    var group: pid_t?
    var arguments = ["claude"]
    var executable = "/Users/a/.local/bin/claude"
    var surface: String? = ClaudeProcessTests.surface
  }

  private static func find(_ rows: Row..., foreground: pid_t = 0) -> pid_t? {
    let zmx = Row(pid: daemon, parent: 1, terminal: nil, arguments: ["zmx"], executable: "/zmx", surface: nil)
    let zsh = Row(pid: shell, parent: daemon, arguments: ["-zsh"], executable: "/bin/zsh", surface: nil)
    let all = [zmx, zsh] + rows
    let search = TabClaudeSearch(
      processes: all.map {
        RunningProcess(
          identity: ProcessIdentity(pid: $0.pid, startedAt: Int64($0.pid)), parent: $0.parent, user: $0.user,
          terminal: $0.terminal, group: $0.group ?? $0.pid, foregroundGroup: foreground)
      },
      launch: { pid in
        all.first { $0.pid == pid }.map {
          ProcessLaunch(
            arguments: $0.arguments, environment: $0.surface.map { ["SUPACODE_SURFACE_ID": $0] } ?? [:],
            executable: $0.executable)
        }
      },
      servesSession: { $0 == daemon }, user: 501)
    return search.claude(in: session)?.pid
  }

  private static let found = Row(pid: 20)

  @Test func theTabsClaudeIsFoundInTheForegroundAndInTheBackground() {
    #expect(Self.find() == nil)
    #expect(Self.find(Self.found, foreground: 20) == 20)
    #expect(Self.find(Self.found, foreground: 11) == 20)
    #expect(Self.find(Row(pid: 20, parent: Self.daemon), foreground: 20) == 20, "the session runs nothing but Claude")
  }

  @Test(arguments: ["/Users/a/claude-code-router/cli.js", "/Users/a/my-claude-code-app/server.js"])
  func aNodeProgramWithClaudeCodeInItsPathIsNotClaude(_ script: String) {
    let node = Row(pid: 19, arguments: ["node", script], executable: "/opt/homebrew/bin/node")
    #expect(Self.find(node, foreground: 19) == nil)
    #expect(Self.find(node, Row(pid: 20, parent: 19), foreground: 19) == 20, "the program started Claude")
    #expect(Self.find(node, Self.found, foreground: 19) == 20, "the program is in front of Claude")
  }

  @Test func theTabsShellCanBelongToMacOSsLogin() {
    let login = Row(pid: 12, parent: Self.daemon, user: 0, arguments: ["login"], executable: "/usr/bin/login")
    let zsh = Row(pid: 13, parent: 12, arguments: ["-/bin/zsh"], executable: "/bin/zsh", surface: nil)
    #expect(Self.find(login, zsh, Row(pid: 20, parent: 13), foreground: 20) == 20)
  }

  @Test func everyInstallationOfClaudeCodeIsClaude() {
    for (arguments, executable) in [
      (["/Users/a/.local/bin/claude", "--resume"], "/Users/a/.local/bin/claude"),
      (["claude"], "/opt/homebrew/bin/claude"),
    ] {
      #expect(Self.find(Row(pid: 20, arguments: arguments, executable: executable)) == 20, "\(arguments)")
    }
  }

  @Test func aProgramThatOnlyCallsItselfClaudeIsNotFound() {
    for (arguments, executable) in [
      (["claude"], "/usr/bin/python3"), (["claude"], "/Users/a/bin/claudette"), (["claude"], ""),
      (["vim", "claude"], "/Users/a/.local/bin/claude"), (["/Users/a/claude/vim"], "/Users/a/claude/vim"),
      (["node", "/Users/a/claude-code/cli.js"], "/Users/a/bin/other"),
      (["claude", "/Users/a/claude-code-router/cli.js"], "/opt/homebrew/bin/node"),
      (["claude", ""], "/opt/homebrew/bin/node"), (["claude"], "/Users/a/.bun/bin/bun"),
      (["node", "/opt/lib/node_modules/@anthropic-ai/claude-code/cli.js"], "/opt/homebrew/bin/node"),
      (["claude", "", "/Users/a/server.js"], "/Users/a/.bun/bin/bun"),
    ] {
      #expect(Self.find(Row(pid: 20, arguments: arguments, executable: executable)) == nil, "\(arguments)")
    }
  }

  @Test func anotherUsersClaudeIsNotFound() {
    #expect(Self.find(Row(pid: 20, user: 502), foreground: 20) == nil)
    #expect(Self.find(Row(pid: 20, user: 0), foreground: 20) == nil)
  }

  @Test func aClaudeOfAnotherTabIsNotFound() {
    #expect(Self.find(Row(pid: 20, surface: nil), foreground: 20) == nil)
    #expect(Self.find(Row(pid: 20, surface: UUID().uuidString), foreground: 20) == nil)
    let otherDaemon = Row(pid: 30, parent: 1, terminal: nil, arguments: ["zmx"], executable: "/zmx", surface: nil)
    let otherShell = Row(pid: 31, parent: 30, terminal: 8, arguments: ["-zsh"], executable: "/bin/zsh")
    #expect(Self.find(otherDaemon, otherShell, Row(pid: 20, parent: 31, terminal: 8), foreground: 20) == nil)
  }

  @Test func aClaudeThatOnlyInheritedTheTabsEnvironmentIsNotFound() {
    #expect(Self.find(Row(pid: 20, terminal: nil), foreground: 20) == nil, "without a terminal")
    #expect(Self.find(Row(pid: 20, terminal: 8), foreground: 20) == nil, "in a terminal a program of the tab made")
    #expect(Self.find(Row(pid: 20, parent: 1), foreground: 20) == nil, "nobody in the tab started it any more")
    #expect(Self.find(Row(pid: 20, parent: 99), foreground: 20) == nil, "its parent is gone")
    let circle = [Row(pid: 20, parent: 21), Row(pid: 21, parent: 20, surface: nil)]
    #expect(Self.find(circle[0], circle[1]) == nil)
  }

  @Test func aClaudeThatAClaudeStartedIsNotTheTabs() {
    let inner = Row(pid: 30, parent: 20)
    #expect(Self.find(Self.found, inner, foreground: 30) == 20)
    #expect(Self.find(inner, Self.found, foreground: 20) == 20)
    let between = Row(pid: 25, parent: 20, arguments: ["zsh", "-c", "claude"], executable: "/bin/zsh")
    #expect(Self.find(Self.found, between, Row(pid: 30, parent: 25), foreground: 30) == 20)
    let elsewhere = Row(pid: 20, surface: UUID().uuidString)
    #expect(Self.find(elsewhere, inner, foreground: 30) == nil, "started by a Claude that isn't this tab's")
  }

  @Test func ofTwoClaudesTheOneInTheForegroundIsFound() {
    let other = Row(pid: 21)
    #expect(Self.find(Self.found, other, foreground: 20) == 20)
    #expect(Self.find(Self.found, other, foreground: 21) == 21)
    #expect(Self.find(Self.found, other, foreground: 11) == nil)
    #expect(Self.find(Row(pid: 20, group: 20), Row(pid: 21, group: 20), foreground: 20) == nil)
    #expect(Self.find(Self.found, other, Row(pid: 22), foreground: 21) == 21)
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeInTheTabsShellIsFound() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let claude = try await claudes.claude()
    try await claudes.run(claude.text)
    let pid = try await claudes.pid(claude.started)
    #expect(claudes.found() == pid)
    #expect(claudes.found(reported: getpid()) == pid, "the reported process is no Claude of this tab any more")
    #expect(claudes.found(reported: 999_999) == pid)
    let other = try await FakeClaude.start(in: host)
    #expect(claudes.found(reported: other.pid) == other.pid)
    #expect(claudes.found(in: DeviceGateHost.stoppedSession) == nil)
    kill(pid, SIGKILL)
    #expect(try await host.eventually { claudes.found() == nil })
  }

  @Test(.timeLimit(.minutes(2)))
  func ofTwoClaudesInTheTabsShellTheOneInTheForegroundIsFound() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let background = try await claudes.claude()
    let foreground = try await claudes.claude()
    try await claudes.run(background.text + " &", foreground.text)
    let first = try await claudes.pid(background.started)
    let second = try await claudes.pid(foreground.started)
    #expect(claudes.found() == second)
    kill(second, SIGKILL)
    #expect(try await host.eventually { claudes.found() == first })
  }

  @Test(.timeLimit(.minutes(2)))
  func ofTwoClaudesInTheBackgroundNoneIsFound() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let lines = [try await claudes.claude(), try await claudes.claude()]
    try await claudes.run(lines[0].text + " &", lines[1].text + " &")
    let first = try await claudes.pid(lines[0].started)
    let second = try await claudes.pid(lines[1].started)
    #expect(claudes.found() == nil)
    kill(second, SIGKILL)
    #expect(try await host.eventually { claudes.found() == first })
  }

  @Test(.timeLimit(.minutes(2)))
  func theClaudeThatStartedAnotherIsFound() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let inner = try await claudes.claude()
    let outer = try await claudes.claude(starting: inner)
    try await claudes.run(outer.text)
    let innerPID = try await claudes.pid(inner.started)
    let outerPID = try await claudes.pid(outer.started)
    #expect(claudes.found() == outerPID)
    kill(outerPID, SIGKILL)
    #expect(try await host.eventually { ProcessIdentity.of(outerPID) == nil })
    #expect(ProcessIdentity.of(innerPID) != nil)
    #expect(claudes.found() == nil, "it outlived the Claude that started it")
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeInATerminalMadeInTheTabIsNotFound() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let claude = try await claudes.claude()
    let script = host.root.appending(path: "elsewhere")
    try Data(claude.text.utf8).write(to: script)
    try await claudes.run("script -q /dev/null /bin/bash " + script.path(percentEncoded: false))
    let pid = try await claudes.pid(claude.started)
    #expect(ProcessLaunch.of(pid)?.environment["SUPACODE_SURFACE_ID"] == claudes.surface)
    #expect(claudes.found() == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeInAnotherTabsTerminalIsNotFound() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    try await host.startSession()
    let claudes = SessionClaudes(host: host)
    let claude = try await claudes.claude()
    try await claudes.run(claude.text, in: DeviceGateHost.stoppedSession)
    _ = try await claudes.pid(claude.started)
    #expect(claudes.found() == nil)
    #expect(claudes.found(in: DeviceGateHost.stoppedSession) == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func aProgramInTheTabsShellThatOnlyCallsItselfClaudeIsNotFound() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let other = try await claudes.claude("other", calledClaude: true)
    try await claudes.run(other.text)
    let pid = try await claudes.pid(other.started)
    #expect(ProcessLaunch.of(pid)?.arguments.first == "claude")
    #expect(claudes.found() == nil)
    #expect(claudes.found(reported: pid) == nil)
  }
}
