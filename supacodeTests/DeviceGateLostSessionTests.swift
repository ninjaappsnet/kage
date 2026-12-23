import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateLostSessionTests {
  private static let window = TerminalWindow(rows: 31, columns: 57)
  private static let socketName = "z/" + DeviceGateHost.session

  @Test(.timeLimit(.minutes(1)))
  func aSessionEndsWithTheProcessThatRunsTheTests() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    try await host.startSession()
    let session = host.sessionProcesses.value
    #expect(session.count == 2 && session.allSatisfy(\.isRunning))
    try #require(host.sessionGuards.first).closeLife()
    #expect(try await host.eventually { !session.contains(where: \.isRunning) })
  }

  @Test(.timeLimit(.minutes(1)))
  func theGuardOfASessionEndsWithItsHost() async throws {
    let host = try DeviceGateHost()
    try await host.startSession()
    let sessionGuard = try #require(host.sessionGuards.first)
    #expect(sessionGuard.isRunning)
    host.shutdown()
    while sessionGuard.isRunning { try await ClaudeHookBench.pause(0.05) }
    #expect(!FileManager.default.fileExists(atPath: host.root.path(percentEncoded: false)))
  }

  @Test(.timeLimit(.minutes(2)), arguments: [DeviceAccess.typing, .view])
  func aSessionWhoseDaemonDiedIsRefusedAndNothingIsStarted(_ access: DeviceAccess) async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    try await host.startSession()
    let daemon = try #require(host.sessionProcesses.value.last)
    #expect(host.sessionProcesses.value.count == 2)
    kill(daemon.pid, SIGKILL)
    #expect(try await host.eventually { !daemon.isRunning })
    let socket = host.root.appending(path: Self.socketName).path(percentEncoded: false)
    try #require(FileManager.default.fileExists(atPath: socket))

    let verb = access == .typing ? "attach" : "watch"
    let gate = try openGate("kage1 \(verb) \(DeviceGateHost.session)", host, device, access)
    #expect(await gate.waits(for: DeviceGateRefusal.unknownTarget.message))
    #expect(await gate.exitStatus() == 77)
    #expect(try host.logEntries().last?.reason == DeviceGateRefusal.unknownTarget.rawValue)
    #expect(!FileManager.default.fileExists(atPath: shellMark(host)), "a shell was started")
    #expect(!DeviceSessionWatch.isServed(socket), "a new session took the old one's place")
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(2)))
  func aSessionThatDiesJustAfterTheGateLookedStartsNoShell() async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let socket = host.root.appending(path: Self.socketName).path(percentEncoded: false)
    let dying = try DyingZmxServer(path: socket)
    let gate = try openGate("kage1 attach \(DeviceGateHost.session)", host, device, .typing)
    let status = await gate.exitStatus()
    #expect(status == 0 || status == 1)
    #expect(try await host.eventually { dying.hasAnswered.value })
    #expect(!FileManager.default.fileExists(atPath: shellMark(host)), "a shell was started")
    #expect(try await host.eventually { !DeviceSessionWatch.isServed(socket) }, "a session was left running")
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["type \(DeviceGateHost.session)", "fit \(DeviceGateHost.session) 31 57"])
  func typingIntoOrFittingASessionWhoseDaemonDiedIsRefused(_ command: String) async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    try await host.startSession()
    let daemon = try #require(host.sessionProcesses.value.last)
    #expect(host.sessionProcesses.value.count == 2)
    kill(daemon.pid, SIGKILL)
    #expect(try await host.eventually { !daemon.isRunning })
    let socket = host.root.appending(path: Self.socketName).path(percentEncoded: false)
    try #require(FileManager.default.fileExists(atPath: socket))
    let run = try await host.gate("kage1 " + command, as: device, .typing, input: Data("x".utf8))
    #expect(run.status == 77 && run.output.isEmpty)
    #expect(run.error.contains(DeviceGateRefusal.unknownTarget.message), "\(run.error)")
    #expect(try host.logEntries().last?.reason == DeviceGateRefusal.unknownTarget.rawValue)
    #expect(!DeviceSessionWatch.isServed(socket), "a new session took the old one's place")
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["type \(DeviceGateHost.session)", "fit \(DeviceGateHost.session) 31 57"])
  func aSessionThatDiesJustAfterTheGateLookedIsNeverSaidToBeOpen(_ command: String) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let dying = try DyingZmxServer(path: host.root.appending(path: Self.socketName).path(percentEncoded: false))
    let run = try await host.gate("kage1 " + command, as: device, .typing, input: Data("x".utf8))
    #expect(run.status == 77 && run.output.isEmpty)
    #expect(run.error.contains(DeviceGateRefusal.unknownTarget.message), "\(run.error)")
    #expect(try await host.eventually { dying.hasAnswered.value })
  }

  @Test(.timeLimit(.minutes(2)), arguments: [true, false])
  func typingEndsWithTheSession(_ isKilled: Bool) async throws {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let keys = try await host.startKeyRecorder()
    let typing = try host.openGate("kage1 type \(DeviceGateHost.session)", as: device, .typing)
    #expect(await typing.waits { !typing.bytes.isEmpty })
    try typing.send(Data("x".utf8))
    #expect(try await host.received("x", in: keys))
    if isKilled {
      kill(try #require(host.sessionProcesses.value.last).pid, SIGKILL)
    } else {
      await host.stopSession()
    }
    #expect(await typing.exitStatus() == 0)
    #expect(typing.bytes == Data([DeviceTypingSignal.opened.rawValue]))
    await host.stopSession()
    host.shutdown()
  }

  @Test(.timeLimit(.minutes(2)), arguments: [true, false])
  func aRefusalToADeviceThatIsGoneEndsTheGateQuietly(_ isPairing: Bool) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let credential =
      isPairing ? ["--pairing", UUID().uuidString] : ["--device", device.id.uuidString, "--access", "view"]
    let errors = Pipe()
    try errors.fileHandleForReading.close()
    let gate = Process()
    gate.executableURL = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    gate.arguments = ["host", "gate"] + credential
    gate.environment = host.processEnvironment(["SSH_ORIGINAL_COMMAND": "cat /etc/passwd"])
    gate.standardInput = FileHandle.nullDevice
    gate.standardOutput = FileHandle.nullDevice
    gate.standardError = errors
    try await gate.runToExit()
    #expect(gate.terminationReason == .exit)
    #expect(gate.terminationStatus == 77)
    #expect(try host.logEntries().last?.event == .refused)
  }

  @Test
  func watchingASessionNobodyServesIsRefusedAsUnknown() throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let socket = host.root.appending(path: Self.socketName).path(percentEncoded: false)
    #expect(throws: DeviceGateRefusal.unknownTarget) {
      try DeviceSessionWatch(socketPath: socket, input: STDIN_FILENO, output: STDOUT_FILENO)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func lookingWhetherASessionRunsChangesNothingInIt() async throws {
    let host = try DeviceGateHost()
    let keys = host.root.appending(path: "keys")
    let program = host.root.appending(path: "program.sh")
    let script = "stty raw -echo; printf '\\033[?1004hPROGRAM-%s' READY; cat >'\(keys.path(percentEncoded: false))'\n"
    try Data(script.utf8).write(to: program)
    try await host.startSession(running: "sh", program.path(percentEncoded: false))
    let socket = host.root.appending(path: Self.socketName).path(percentEncoded: false)
    let alone = try await host.terminalSize()
    for _ in 0..<50 { #expect(DeviceSessionWatch.isServed(socket)) }
    #expect(try await host.eventually { try await clients(host) == "0" })
    #expect(try await host.terminalSize() == alone)
    #expect(received(keys).isEmpty)

    let zmx = try #require(Bundle.main.resourceURL?.appending(path: "zmx/zmx"))
    let mac = try DeviceGateTerminal(
      zmx, ["attach", DeviceGateHost.session], window: Self.window, environment: host.processEnvironment())
    #expect(await mac.waits(for: "PROGRAM-READY"))
    #expect(try await host.eventually { try await host.terminalSize() == Self.window.description })
    let focused = "\u{1B}[I"
    #expect(try await host.eventually { received(keys) == focused })
    for _ in 0..<50 { #expect(DeviceSessionWatch.isServed(socket)) }
    #expect(try await host.eventually { try await clients(host) == "1" })
    let onlyPassedOnFromTheLeader = "\u{1B}[?62;22c"
    try mac.send(onlyPassedOnFromTheLeader)
    let hasLead = try await host.eventually { received(keys) == focused + onlyPassedOnFromTheLeader }
    #expect(hasLead, "the Mac lost the lead")
    #expect(try await host.terminalSize() == Self.window.description)
    mac.stop()
    await host.stopSession()
    host.shutdown()
  }

  private func openGate(
    _ command: String, _ host: DeviceGateHost, _ device: PairedDevice, _ access: DeviceAccess
  ) throws -> DeviceGateTerminal {
    let shell = host.root.appending(path: "shell")
    try Data("#!/bin/sh\n: >'\(shellMark(host))'\n".utf8).write(to: shell)
    chmod(shell.path(percentEncoded: false), 0o700)
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    return try DeviceGateTerminal(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", access.rawValue], window: Self.window,
      environment: host.processEnvironment([
        "SSH_ORIGINAL_COMMAND": command, "TERM": "xterm-256color", "SHELL": shell.path(percentEncoded: false),
      ]),
      lifetime: 15)
  }

  private func shellMark(_ host: DeviceGateHost) -> String {
    host.root.appending(path: "shell-started").path(percentEncoded: false)
  }

  private func received(_ keys: URL) -> String {
    (try? String(contentsOf: keys, encoding: .utf8)) ?? ""
  }

  private func clients(_ host: DeviceGateHost) async throws -> String? {
    let list = try await host.zmx("list").output
    let line = list.split(separator: "\n").first { $0.contains(DeviceGateHost.session) }
    let words = line?.split(whereSeparator: \.isWhitespace)
    return words?.first { $0.hasPrefix("clients=") }.map { String($0.dropFirst(8)) }
  }
}

/// Lets one connection in and is gone, its socket left behind.
/// It never accepts that connection, so nobody else gets into its queue of one.
nonisolated private final class DyingZmxServer: Sendable {
  let hasAnswered = LockIsolated(false)

  init(path: String) throws {
    let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = path.utf8CString
    try #require(bytes.count <= MemoryLayout.size(ofValue: address.sun_path))
    withUnsafeMutableBytes(of: &address.sun_path) { target in bytes.withUnsafeBytes { target.copyMemory(from: $0) } }
    let length = socklen_t(MemoryLayout<sockaddr_un>.size)
    let isBound = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) == 0 }
    }
    try #require(isBound && listen(listener, 1) == 0)
    let hasAnswered = hasAnswered
    Thread.detachNewThread {
      var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
      let isAsked = poll(&waiting, 1, -1) == 1
      hasAnswered.setValue(isAsked)
      close(listener)
    }
  }
}
