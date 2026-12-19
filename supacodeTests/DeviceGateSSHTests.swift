import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateSSHTests {
  private static let ssh = DeviceGateSSHServer.ssh

  @Test(.timeLimit(.minutes(3)), arguments: DeviceAccess.allCases)
  func anythingButAKageActionIsRefused(_ access: DeviceAccess) async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let allowed = try await server.ssh(access, [], "kage1 snapshot")
    #expect(allowed.status == 0, "\(allowed.error)")
    #expect(allowed.output.contains(DeviceGateHost.session))

    let mark = server.host.root.appending(path: "pwned").path(percentEncoded: false)
    for command in [
      "touch \(mark)", "kage1 snapshot; touch \(mark)", "kage1 snapshot $(touch \(mark))",
      "kage1 snapshot\ntouch \(mark)", "sh -c 'touch \(mark)'",
    ] {
      let run = try await server.ssh(access, [], command)
      #expect(run.status == 77, "\(command)")
      #expect(run.output.isEmpty)
    }
    let shell = try await server.ssh(access, ["-T"])
    #expect(shell.status == 77)
    #expect(!FileManager.default.fileExists(atPath: mark))

    let source = server.keyPath(.view) + ".pub"
    let copy = try await server.host.run(
      URL(filePath: "/usr/bin/scp"), server.arguments(access) + [source, "127.0.0.1:" + mark])
    #expect(copy.status != 0)
    let old = try await server.host.run(
      URL(filePath: "/usr/bin/scp"), server.arguments(access, ["-O"]) + [source, "127.0.0.1:" + mark])
    #expect(old.status != 0)
    #expect(!FileManager.default.fileExists(atPath: mark))

    let direct = try await server.ssh(access, ["-W", "127.0.0.1:\(server.port)"])
    #expect(direct.status != 0)
    #expect(!direct.output.contains("SSH-2.0"))
    let remote = try await server.ssh(
      access, ["-N", "-o", "ExitOnForwardFailure=yes", "-R", "127.0.0.1:0:127.0.0.1:\(server.port)"])
    #expect(remote.status == 255)
  }

  @Test(.timeLimit(.minutes(2)))
  func theViewKeyCannotTakeATerminalOrAct() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    try await server.host.startSession()
    let attach = try await server.ssh(.view, ["-tt"], "kage1 attach \(DeviceGateHost.session)")
    #expect(attach.status != 0)
    let merge = try await server.ssh(
      .view, [], "kage1 pull-request \(DeviceGateHost.encodedWorktreeID) 1 merge")
    #expect(merge.status == 77)
    #expect(server.host.queries.value.isEmpty)
    await server.host.stopSession()
  }

  @Test(.timeLimit(.minutes(2)))
  func theTypingKeyTypesIntoASession() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    try await server.host.startSession()
    let attach = try DeviceGateStream(
      Self.ssh, server.arguments(.typing, ["-tt"]) + ["127.0.0.1", "kage1 attach \(DeviceGateHost.session)"],
      environment: server.host.processEnvironment(["TERM": "xterm-256color"]))
    let isShown = await attach.waits(for: "ZMX_TASK_COMPLETED")
    #expect(isShown)
    if isShown {
      try attach.send(Data("typed-on-the-phone\r".utf8))
      let isEchoed = await attach.waits(for: "typed-on-the-phone")
      #expect(isEchoed)
      #expect(try await server.host.screen().contains("typed-on-the-phone"))
    }
    attach.stop()
    await server.host.stopSession()
  }

  @Test(.timeLimit(.minutes(2)), arguments: DeviceAccess.allCases)
  func aRemovedDeviceIsCutOffAndStaysOut(_ access: DeviceAccess) async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    try await server.host.startSession()
    let verb = access == .view ? "watch" : "attach"
    let open = try DeviceGateStream(
      Self.ssh,
      server.arguments(access, access == .view ? ["-T"] : ["-tt"])
        + ["127.0.0.1", "kage1 \(verb) \(DeviceGateHost.session)"],
      environment: server.host.processEnvironment(["TERM": "xterm-256color"]))
    let isShown = await open.waits(for: "ZMX_TASK_COMPLETED")
    #expect(isShown)

    let start = ContinuousClock.now
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let removal = try DeviceGateStream(
      cli, ["host", "device", "remove", server.device.id.uuidString], environment: server.host.processEnvironment())
    #expect(await removal.exitStatus() == 0)
    let ended = try #require(await open.exit())
    #expect(ended.instant - start < .seconds(2))
    for access in DeviceAccess.allCases {
      let again = try await server.ssh(access, [], "kage1 snapshot")
      #expect(again.status == 255)
    }
    #expect(!FileManager.default.fileExists(atPath: server.host.paths.authorizedKeys.path(percentEncoded: false)))
    open.stop()
    await server.host.stopSession()
  }

  @Test(.timeLimit(.minutes(2)))
  func aConnectionThatWentIdleIsEndedOnRemoval() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let shared = try await server.sharedConnection(.view, "c-used")
    defer { shared.stop() }
    let used = try await server.host.run(
      Self.ssh, server.arguments(.view, [], control: server.controlPath("c-used")) + ["127.0.0.1", "kage1 snapshot"])
    #expect(used.status == 0, "\(used.error)")
    let start = try await server.remove()
    let ended = try #require(await shared.exit())
    #expect(ended.instant - start < .seconds(2))
  }

  @Test(.timeLimit(.minutes(2)))
  func anUnusedConnectionClosesAtItsFirstRequestAfterRemoval() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let shared = try await server.sharedConnection(.typing, "c-unused")
    defer { shared.stop() }
    _ = try await server.remove()
    let start = ContinuousClock.now
    let late = try await server.host.run(
      Self.ssh,
      server.arguments(.typing, [], control: server.controlPath("c-unused")) + ["127.0.0.1", "kage1 snapshot"])
    #expect(late.status != 0)
    #expect(!late.output.contains(DeviceGateHost.session))
    let ended = try #require(await shared.exit())
    #expect(ended.instant - start < .seconds(2))
  }

  @Test(.timeLimit(.minutes(2)))
  func aConnectionThatCannotBeRecordedIsEnded() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let shared = try await server.sharedConnection(.typing, "c-unrecorded")
    defer { shared.stop() }
    let folder = server.host.paths.connections(server.device.id)
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(
      at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: folder)
    let start = ContinuousClock.now
    let refused = try await server.host.run(
      Self.ssh,
      server.arguments(.typing, [], control: server.controlPath("c-unrecorded")) + ["127.0.0.1", "kage1 snapshot"])
    #expect(refused.status != 0)
    #expect(!refused.output.contains(DeviceGateHost.session))
    let ended = try #require(await shared.exit())
    #expect(ended.instant - start < .seconds(2))
  }

  @Test(.timeLimit(.minutes(2)), arguments: DeviceAccess.allCases)
  func noKeyCanForwardOrRunStartupFiles(_ access: DeviceAccess) async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let run = try await server.host.run(
      Self.ssh,
      server.arguments(access, ["-v", "-o", "LogLevel=DEBUG1"]) + ["127.0.0.1", "kage1 snapshot"])
    #expect(run.status == 0, "\(run.error)")
    let options = try #require(run.error.split(whereSeparator: \.isNewline).first { $0.contains("key options:") })
    let named = options.split(separator: "key options:").last?.split(separator: " ").map(String.init) ?? []
    #expect(named.contains("command"))
    #expect(Set(named).isSubset(of: access == .typing ? ["command", "pty"] : ["command"]), "\(options)")
  }

  @Test(.timeLimit(.minutes(2)))
  func attachingASessionThatIsNotRunningStartsNothing() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let attach = try DeviceGateStream(
      Self.ssh,
      server.arguments(.typing, ["-tt"]) + ["127.0.0.1", "kage1 attach \(DeviceGateHost.stoppedSession)"],
      environment: server.host.processEnvironment(["TERM": "xterm-256color"]), lifetime: 15)
    defer { attach.stop() }
    #expect(await attach.exitStatus() == 77)
    #expect(try await !server.host.sessionExists(DeviceGateHost.stoppedSession))
  }

  @Test(.timeLimit(.minutes(3)))
  func manyRequestsAtOnceOverOneConnectionAreAllAnswered() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let shared = try await server.sharedConnection(.view, "c-busy")
    defer { shared.stop() }
    let arguments =
      server.arguments(.view, [], control: server.controlPath("c-busy")) + ["127.0.0.1", "kage1 snapshot"]
    var failures: [String] = []
    for _ in 0..<25 {
      let statuses = try await withThrowingTaskGroup(of: DeviceGateRun.self) { group in
        for _ in 0..<8 {
          group.addTask { try await server.host.run(Self.ssh, arguments) }
        }
        var runs: [DeviceGateRun] = []
        for try await run in group { runs.append(run) }
        return runs
      }
      failures += statuses.filter { $0.status != 0 }.map { "\($0.status) \($0.error)" }
    }
    #expect(failures.isEmpty, "\(failures.prefix(3))")
    let check = try await server.host.run(
      Self.ssh, server.arguments(.view, ["-O", "check"], control: server.controlPath("c-busy")) + ["127.0.0.1"])
    #expect(check.status == 0)
  }

  @Test(.timeLimit(.minutes(3)))
  func typingEndsAloneAndTheConnectionGoesOn() async throws {
    let server = try await DeviceGateSSHServer.start()
    let host = server.host
    let keys = try await host.startKeyRecorder()
    let size = try await host.terminalSize()
    let shared = try await server.sharedConnection(.typing, "c-type")
    let over = server.arguments(.typing, ["-T"], control: server.controlPath("c-type")) + ["127.0.0.1"]
    func open(_ command: String) throws -> DeviceGateStream {
      try DeviceGateStream(Self.ssh, over + [command], environment: host.processEnvironment())
    }
    let watch = try open("kage1 watch \(DeviceGateHost.session)")
    #expect(await watch.waits(for: "PROGRAM-READY"))
    var typed = ""
    for word in ["first", "\u{03}second"] {
      let typing = try open("kage1 type \(DeviceGateHost.session)")
      #expect(await typing.waits { typing.bytes == Data([DeviceTypingSignal.opened.rawValue]) })
      try typing.send(Data(word.utf8))
      typed += word
      #expect(try await host.received(typed, in: keys))
      try typing.closeInput()
      #expect(await typing.exitStatus() == 0)
    }
    let snapshot = try await host.run(Self.ssh, over + ["kage1 snapshot"])
    #expect(snapshot.status == 0, "\(snapshot.error)")
    _ = try await host.zmx("print", DeviceGateHost.session, "STILL-WATCHED")
    #expect(await watch.waits(for: "STILL-WATCHED"))
    #expect(try await host.terminalSize() == size)
    watch.stop()
    shared.stop()
    await host.stopSession()
    server.stop()
  }
}
