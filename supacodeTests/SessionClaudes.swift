import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// Made-up Claudes in the terminals of real zmx sessions, as a tab's shell starts them.
@MainActor
struct SessionClaudes {
  struct Line {
    var text: String
    var started: Started
  }

  struct Started {
    var number: URL
    var program: URL
  }

  let host: DeviceGateHost
  var surface = String(DeviceGateHost.session.dropFirst("supa-".count)).uppercased()

  func claude(_ name: String = "claude", calledClaude: Bool = false) async throws -> Line {
    let program = try await host.program(name)
    return line(program, calledClaude ? "exec -a claude \"$2\" 600" : "exec \"$2\" 600")
  }

  func claude(starting inner: Line) async throws -> Line {
    let program = try await host.program(copying: "/bin/bash")
    let script = host.root.appending(path: "inner-\(UUID().uuidString.prefix(8))")
    try Data((inner.text + "\nwait\n").utf8).write(to: script)
    return line(program, "exec \"$2\" \(script.path(percentEncoded: false))")
  }

  /// The shell that runs the lines has job control, so a line that ends with & is in the background.
  func run(_ lines: String..., in session: String = DeviceGateHost.session) async throws {
    let script = host.root.appending(path: "lines-\(UUID().uuidString.prefix(8))")
    try Data(lines.joined(separator: "\n").utf8).write(to: script)
    try await host.startSession(session, running: ".", script.path(percentEncoded: false))
  }

  func pid(_ started: Started) async throws -> pid_t {
    var found: pid_t?
    let isRunning = try await host.eventually {
      found = (try? String(contentsOf: started.number, encoding: .utf8))
        .flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
      return found.flatMap(ProcessLaunch.of)?.executable == started.program.path(percentEncoded: false)
    }
    try #require(isRunning)
    let pid = try #require(found)
    host.sessionProcesses.withValue { $0 += [ProcessIdentity.of(pid)].compactMap { $0 } }
    return pid
  }

  func talks(_ pid: pid_t, in sessionID: String = FakeClaude.first, _ rows: Data...) throws -> FakeClaude {
    let folder = host.paths.home.appending(path: ".claude", directoryHint: .isDirectory)
    for name in ["sessions", "projects/-tmp-project"] {
      try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
    }
    let claude = FakeClaude(pid: pid, folder: folder)
    try claude.isIn(sessionID)
    for row in rows { try claude.write(row, to: sessionID) }
    return claude
  }

  func found(in session: String = DeviceGateHost.session, reported: pid_t? = nil) -> pid_t? {
    ClaudeProcess.running(
      in: session, reported: reported, socket: host.root.appending(path: "z/" + session).path(percentEncoded: false),
      home: host.paths.home)?.identity.pid
  }

  private func line(_ program: URL, _ start: String) -> Line {
    let number = host.root.appending(path: "pid-of-\(UUID().uuidString.prefix(8))")
    let text =
      "SUPACODE_SURFACE_ID=\(surface) /bin/bash -c 'echo $$ >\"$1\"; \(start)' bash "
      + "\(number.path(percentEncoded: false)) \(program.path(percentEncoded: false))"
    return Line(text: text, started: Started(number: number, program: program))
  }
}
