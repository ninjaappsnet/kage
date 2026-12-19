import Darwin
import Foundation
import Testing

@testable import supacode

/// Starts the Claude Code installed on this Mac, so it is off unless `TEST_RUNNER_KAGE_REAL_CLAUDE=1` is set. Its
/// home and configuration are made up, so it has no login, and nothing is typed into it.
@MainActor
@Suite(.serialized)
struct ClaudeProcessRealTests {
  nonisolated private static let isOn = ProcessInfo.processInfo.environment["KAGE_REAL_CLAUDE"] == "1"

  @Test(.enabled(if: isOn), .timeLimit(.minutes(2)))
  func theLookupFindsTheRealClaudeAndItsSession() async throws {
    let installed = URL(
      filePath: try #require(NSHomeDirectoryForUser(NSUserName())) + "/.local/bin/claude")
    try #require(FileManager.default.isExecutableFile(atPath: installed.path(percentEncoded: false)))
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let folder = try configuration(in: host)
    let script = host.root.appending(path: "real")
    let claudes = SessionClaudes(host: host)
    let variables = [
      "HOME": host.paths.home.path(percentEncoded: false), "PATH": "/usr/bin:/bin", "TERM": "xterm-256color",
      "CLAUDE_CONFIG_DIR": folder.path(percentEncoded: false), "SUPACODE_SURFACE_ID": claudes.surface,
      "DISABLE_AUTOUPDATER": "1", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
    ]
    let lines = [
      "cd \(host.root.appending(path: "project").path(percentEncoded: false))",
      "echo $$ >\(script.path(percentEncoded: false)).pid",
      "(sleep 90; ps -wwEp $$ | grep -q \(folder.path(percentEncoded: false)) && kill -9 $$) >/dev/null 2>&1 &",
      "exec env -i " + variables.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        + " \(installed.path(percentEncoded: false)) --tools '' --setting-sources '' --strict-mcp-config",
    ]
    try Data(lines.joined(separator: "\n").utf8).write(to: script)
    try await host.startSession(running: "/bin/bash", script.path(percentEncoded: false))
    var pid: pid_t?
    _ = try await host.eventually {
      pid = (try? String(contentsOf: script.appendingPathExtension("pid"), encoding: .utf8))
        .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
      return pid != nil
    }
    let started = try #require(pid)
    let identity = try #require(ProcessIdentity.of(started))
    defer { ProcessIdentity.end([identity]) }

    var found: ClaudeProcess?
    let hasSession = try await host.eventually {
      found = ClaudeProcess.running(
        in: DeviceGateHost.session, reported: nil,
        socket: host.root.appending(path: "z/" + DeviceGateHost.session).path(percentEncoded: false),
        home: host.paths.home)
      return found?.sessionID != nil
    }
    #expect(hasSession)
    #expect(found?.identity == identity)
    #expect(found?.folder == folder.path(percentEncoded: false))
    let written = try Data(contentsOf: folder.appending(path: "sessions/\(started).json"))
    #expect(found?.sessionID == ClaudeSessionFile(written, pid: started)?.sessionID)
  }

  private func configuration(in host: DeviceGateHost) throws -> URL {
    let folder = host.root.appending(path: "claude")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let project = "/private" + host.root.appending(path: "project").path(percentEncoded: false)
    let settings: [String: Any] = [
      "hasCompletedOnboarding": true, "theme": "dark", "projects": [project: ["hasTrustDialogAccepted": true]],
    ]
    try JSONSerialization.data(withJSONObject: settings).write(to: folder.appending(path: ".claude.json"))
    return folder
  }
}
