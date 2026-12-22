import ConcurrencyExtras
import CryptoKit
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DevicePairingSSHTests {
  private static let ssh = URL(filePath: "/usr/bin/ssh")

  private struct Server {
    let host: DeviceGateHost
    let port: UInt16
    let process: Process
    let hostKey: String
    let cliPath: String

    func stop() {
      if process.isRunning { process.terminate() }
      host.shutdown()
    }

    var details: DevicePairingHost {
      DevicePairingHost(
        macName: "Test Mac", user: NSUserName(), port: Int(port), addresses: ["127.0.0.1"], hostKeys: [hostKey])
    }

    func pairing(now: Date = Date()) -> DevicePairing {
      var pairing = DevicePairing(registry: DeviceRegistry(paths: host.paths))
      pairing.now = { now }
      return pairing
    }

    func start(now: Date = Date()) throws -> DevicePairingInvite {
      try pairing(now: now).start(host: details, cliPath: cliPath)
    }

    func keyFile(_ invite: DevicePairingInvite) throws -> String {
      let url = host.root.appending(path: "pairing-\(invite.id.uuidString)")
      let pem = try P256.Signing.PrivateKey(rawRepresentation: invite.key).pemRepresentation
      try Data((pem + "\n").utf8).write(to: url)
      chmod(url.path(percentEncoded: false), 0o600)
      return url.path(percentEncoded: false)
    }

    func requests(_ id: UUID) throws -> [String] {
      try pairing().windows().first { $0.id == id }?.requests.map(\.name) ?? []
    }

    func arguments(key: String, _ extra: [String] = []) -> [String] {
      [
        "-F", "/dev/null", "-i", key, "-o", "Port=\(port)", "-o", "IdentitiesOnly=yes",
        "-o", "IdentityAgent=none", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
        "-o", "BatchMode=yes", "-o", "ControlPath=none", "-o", "LogLevel=ERROR",
      ] + extra
    }

    func ssh(key: String, _ extra: [String] = [], _ command: String...) async throws -> DeviceGateRun {
      try await host.run(DevicePairingSSHTests.ssh, arguments(key: key, extra) + ["127.0.0.1"] + command)
    }

    func keyPair(_ name: String) async throws -> (path: String, key: DeviceKey) {
      let url = host.root.appending(path: name)
      let made = try await host.run(
        URL(filePath: "/usr/bin/ssh-keygen"),
        ["-q", "-t", "ecdsa", "-b", "256", "-N", "", "-f", url.path(percentEncoded: false)])
      try #require(made.status == 0, "\(made.error)")
      let text = try String(contentsOf: url.appendingPathExtension("pub"), encoding: .utf8)
      return (
        url.path(percentEncoded: false), try #require(DeviceKey(text.trimmingCharacters(in: .whitespacesAndNewlines)))
      )
    }

    func pairingLine(_ id: UUID) -> String? {
      let text = (try? String(contentsOf: host.paths.authorizedKeys, encoding: .utf8)) ?? ""
      return text.split(separator: "\n").first { $0.hasSuffix(" kage-pairing-" + id.uuidString.lowercased()) }
        .map(String.init)
    }
  }

  private func startServer() async throws -> Server {
    let host = try DeviceGateHost()
    let root = host.root
    let made = try await host.run(
      URL(filePath: "/usr/bin/ssh-keygen"),
      ["-q", "-t", "ed25519", "-N", "", "-f", root.appending(path: "hostkey").path(percentEncoded: false)])
    try #require(made.status == 0, "\(made.error)")
    let hostKey = try String(contentsOf: root.appending(path: "hostkey.pub"), encoding: .utf8)
      .split(separator: " ").prefix(2).joined(separator: " ")
    let port = try Self.freePort()
    let environment = host.environment.filter { $0.key != "SSH_CONNECTION" }.map { "\($0.key)=\($0.value)" }
    let config = """
      Port \(port)
      ListenAddress 127.0.0.1
      HostKey \(root.appending(path: "hostkey").path(percentEncoded: false))
      PidFile none
      AuthorizedKeysFile \(host.paths.authorizedKeys.path(percentEncoded: false))
      PasswordAuthentication no
      KbdInteractiveAuthentication no
      UsePAM no
      StrictModes no
      AllowAgentForwarding yes
      AllowTcpForwarding yes
      Subsystem sftp /usr/libexec/sftp-server
      SetEnv \(environment.joined(separator: " "))
      """
    let configURL = root.appending(path: "sshd_config")
    try Data((config + "\n").utf8).write(to: configURL)
    let process = Process()
    process.executableURL = URL(filePath: "/usr/sbin/sshd")
    process.arguments = ["-D", "-e", "-f", configURL.path(percentEncoded: false)]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    var isListening = false
    for _ in 0..<200 where !isListening {
      let probe = try await host.run(URL(filePath: "/usr/bin/nc"), ["-z", "-w", "1", "127.0.0.1", String(port)])
      isListening = probe.status == 0
    }
    try #require(isListening)
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode")).resolvingSymlinksInPath()
    return Server(
      host: host, port: port, process: process, hostKey: hostKey, cliPath: cli.path(percentEncoded: false))
  }

  private static func freePort() throws -> UInt16 {
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(descriptor) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let result = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
        bind(descriptor, raw, length) == 0 && getsockname(descriptor, raw, &length) == 0
      }
    }
    try #require(result)
    return UInt16(bigEndian: address.sin_port)
  }

  private static func request(_ name: String) throws -> DevicePairingRequest {
    DevicePairingRequest(name: name, view: try DeviceGateHost.makeKey(), typing: try DeviceGateHost.makeKey())
  }

  private static func tabRequest(_ action: DeviceGateAction, worktreeID: String, tabID: UUID) -> DeviceGateRequest {
    if action == .startTab { return .startTab(worktreeID: worktreeID, tabID: tabID) }
    return .closeTab(worktreeID: worktreeID, tabID: tabID)
  }

  private static func validRequest(_ action: DeviceGateAction) throws -> DeviceGateRequest {
    let worktreeID = DeviceGateHost.worktreeID
    let tabID = try #require(UUID(uuidString: DeviceGateHost.tabID))
    return switch action {
    case .snapshot: .snapshot
    case .watch: .watch(session: DeviceGateHost.session)
    case .chat: .chat(session: DeviceGateHost.session)
    case .named: .named(session: DeviceGateHost.session)
    case .files: .files
    case .attach: .attach(session: DeviceGateHost.session)
    case .type: .type(session: DeviceGateHost.session)
    case .fit: .fit(session: DeviceGateHost.session, rows: 31, columns: 57)
    case .say: .say(session: DeviceGateHost.session)
    case .image: .image(.png)
    case .startTab, .closeTab: Self.tabRequest(action, worktreeID: worktreeID, tabID: tabID)
    case .newTab: .newTab(worktreeID: worktreeID, tabID: UUID(), .shell)
    case .readNotifications: .readNotifications(worktreeID: worktreeID, notificationID: nil)
    case .pullRequest: .pullRequest(worktreeID: worktreeID, number: 1, .merge)
    case .registerPush, .turnOffPush, .forgetDevice: try Self.ownDeviceRequest(action)
    }
  }

  private static func ownDeviceRequest(_ action: DeviceGateAction) throws -> DeviceGateRequest {
    if action == .forgetDevice { return .forgetThisDevice }
    return .push(action == .turnOffPush ? .turnOff : .register(try PushPhone().address()))
  }

  @Test(.timeLimit(.minutes(3)))
  func thePairingKeyCanSendNoneOfTheGatesOtherActions() async throws {
    let server = try await startServer()
    defer { server.stop() }
    let invite = try #require(try? server.start())
    let key = try server.keyFile(invite)
    for action in DeviceGateAction.allCases {
      let request = try Self.validRequest(action)
      #expect(request.action == action)
      #expect(DeviceGateRequest.parse(request.command) == .success(request))
      let run = try await server.ssh(key: key, [], request.command)
      #expect(run.status == 77, "\(request.command)")
      #expect(run.output.isEmpty, "\(request.command)")
      #expect(run.error.contains(DeviceGateRefusal.unknownAction.message), "\(request.command): \(run.error)")
    }
    #expect(try server.requests(invite.id).isEmpty)
    #expect(server.host.queries.value.isEmpty && server.host.commands.value.isEmpty)
    let refusals = try server.host.logEntries()
    #expect(refusals.count == DeviceGateAction.allCases.count)
    #expect(refusals.allSatisfy { $0.event == .refused && $0.access == "pairing" })
  }

  @Test(.timeLimit(.minutes(3)))
  func thePairingKeyCanOnlySendAPairingRequest() async throws {
    let server = try await startServer()
    defer { server.stop() }
    let invite = try #require(try? server.start())
    let key = try server.keyFile(invite)
    let phone = try Self.request("Phone")
    let paired = try await server.ssh(key: key, [], phone.command)
    #expect(paired.status == 0, "\(paired.error)")
    #expect(try server.requests(invite.id) == ["Phone"])

    let mark = server.host.root.appending(path: "pwned").path(percentEncoded: false)
    let other = try Self.request("Other").command
    for command in [
      "touch \(mark)", "kage1 snapshot", "kage1 watch \(DeviceGateHost.session)", "kage1 files",
      "\(other); touch \(mark)", "\(other) $(touch \(mark))", "\(other)\ntouch \(mark)", "sh -c 'touch \(mark)'",
      "kage1 pair", "kage1 pair Other",
    ] {
      let run = try await server.ssh(key: key, [], command)
      #expect(run.status == 77, "\(command)")
      #expect(run.output.isEmpty, "\(command)")
    }
    let shell = try await server.ssh(key: key, ["-T"])
    #expect(shell.status == 77)
    let terminal = try await server.ssh(key: key, ["-tt"], "tty; touch \(mark)")
    #expect(terminal.status != 0)
    #expect(!FileManager.default.fileExists(atPath: mark))

    let source = server.host.root.appending(path: "hostkey.pub").path(percentEncoded: false)
    for extra in [[], ["-O"]] {
      let copy = try await server.host.run(
        URL(filePath: "/usr/bin/scp"), server.arguments(key: key, extra) + [source, "127.0.0.1:" + mark])
      #expect(copy.status != 0)
    }
    let sftp = try await server.host.run(
      URL(filePath: "/usr/bin/sftp"), server.arguments(key: key, ["-b", "-"]) + ["127.0.0.1"],
      input: Data("put \(source) \(mark)\n".utf8))
    #expect(sftp.status != 0)
    #expect(!FileManager.default.fileExists(atPath: mark))

    let direct = try await server.ssh(key: key, ["-W", "127.0.0.1:\(server.port)"])
    #expect(direct.status != 0)
    #expect(!direct.output.contains("SSH-2.0"))
    let remote = try await server.ssh(
      key: key, ["-N", "-o", "ExitOnForwardFailure=yes", "-R", "127.0.0.1:0:127.0.0.1:\(server.port)"])
    #expect(remote.status == 255)

    let verbose = try await server.ssh(key: key, ["-v", "-o", "LogLevel=DEBUG1"], phone.command)
    #expect(verbose.status == 0, "\(verbose.error)")
    let options = try #require(verbose.error.split(whereSeparator: \.isNewline).first { $0.contains("key options:") })
    let named = String(options.split(separator: "key options:").last ?? "")
    #expect(named.contains("command") && named.contains("expires"), "\(options)")
    let unexpected = named.replacing("command", with: "").replacing("expires", with: "")
      .trimmingCharacters(in: .whitespaces)
    #expect(unexpected.isEmpty, "\(options)")

    #expect(try server.requests(invite.id) == ["Phone"])
    let log = try server.host.logText()
    #expect(!log.contains(phone.view.blob) && !log.contains(phone.typing.blob))
    let entries = try server.host.logEntries()
    #expect(entries.allSatisfy { $0.access == "pairing" && $0.deviceID == invite.id.uuidString.lowercased() })
    #expect(entries.contains { $0.event == .action && $0.device == "Phone" })
    #expect(entries.contains { $0.event == .refused })
  }

  @Test(.timeLimit(.minutes(2)))
  func sshdRefusesThePairingKeyOnceTheExpiryPairStartWroteHasPassed() async throws {
    let server = try await startServer()
    defer { server.stop() }
    let lifetime = TimeInterval(DevicePairing.lifetime.components.seconds)
    let lapsed = try #require(try? server.start(now: Date() - lifetime - 3))
    let current = try #require(try? server.start(now: Date() - lifetime + 30))
    for invite in [lapsed, current] {
      var calendar = Calendar(identifier: .gregorian)
      calendar.timeZone = TimeZone(identifier: "UTC")!
      let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: invite.expiresAt)
      let expiry = String(
        format: "%04d%02d%02d%02d%02d%02dZ", parts.year!, parts.month!, parts.day!, parts.hour!, parts.minute!,
        parts.second!)
      #expect(server.pairingLine(invite.id)?.hasPrefix("restrict,expiry-time=\"\(expiry)\",command=") == true)
    }

    let refused = try await server.ssh(key: try server.keyFile(lapsed), [], try Self.request("Late").command)
    #expect(refused.status == 255, "\(refused.error)")
    #expect(server.pairingLine(lapsed.id) != nil)
    #expect(!FileManager.default.fileExists(atPath: server.host.paths.log.path(percentEncoded: false)))

    let accepted = try await server.ssh(key: try server.keyFile(current), [], try Self.request("On Time").command)
    #expect(accepted.status == 0, "\(accepted.error)")
    #expect(try server.requests(current.id) == ["On Time"])
  }

  @Test(.timeLimit(.minutes(3)))
  func thePairingKeyStopsWorkingWhenItsWindowCloses() async throws {
    let server = try await startServer()
    defer { server.stop() }
    let view = try await server.keyPair("view")
    let typing = try await server.keyPair("typing")
    let phone = DevicePairingRequest(name: "Phone", view: view.key, typing: typing.key)

    let confirmed = try #require(try? server.start())
    let confirmedKey = try server.keyFile(confirmed)
    #expect(try await server.ssh(key: confirmedKey, [], phone.command).status == 0)
    let code = DevicePairingCode.code(pairingID: confirmed.id, view: phone.view, typing: phone.typing)
    let device = try #require(try? server.pairing().confirm(confirmed.id, code: code, cliPath: server.cliPath))
    #expect(device.name == "Phone")
    #expect(try await server.ssh(key: confirmedKey, [], try Self.request("Again").command).status == 255)
    let snapshot = try await server.ssh(key: view.path, [], "kage1 snapshot")
    #expect(snapshot.status == 0, "\(snapshot.error)")
    #expect(snapshot.output.contains(DeviceGateHost.session))

    let cancelled = try #require(try? server.start())
    let cancelledKey = try server.keyFile(cancelled)
    #expect(try await server.ssh(key: cancelledKey, [], try Self.request("First").command).status == 0)
    try server.pairing().cancel(cancelled.id)
    #expect(try await server.ssh(key: cancelledKey, [], try Self.request("Second").command).status == 255)

    let swept = try #require(try? server.start())
    let sweptKey = try server.keyFile(swept)
    #expect(try await server.ssh(key: sweptKey, [], try Self.request("First").command).status == 0)
    try server.pairing(now: Date() + 301).sweep()
    #expect(server.pairingLine(swept.id) == nil)
    #expect(try await server.ssh(key: sweptKey, [], try Self.request("Second").command).status == 255)
  }

  @Test(.timeLimit(.minutes(3)))
  func onlyThatWindowsPairingKeyCanAddARequestToIt() async throws {
    let server = try await startServer()
    defer { server.stop() }
    let view = try await server.keyPair("view")
    let typing = try await server.keyPair("typing")
    _ = try DeviceRegistry(paths: server.host.paths).add(
      name: "Old Phone", viewKey: view.key, typingKey: typing.key, cliPath: server.cliPath)
    let mine = try #require(try? server.start())
    let theirs = try #require(try? server.start())

    for path in [view.path, typing.path] {
      let run = try await server.ssh(key: path, [], try Self.request("Device").command)
      #expect(run.status == 77)
    }
    let stranger = try await server.keyPair("stranger")
    #expect(try await server.ssh(key: stranger.path, [], try Self.request("Stranger").command).status == 255)
    let other = try await server.ssh(key: try server.keyFile(theirs), [], try Self.request("Theirs").command)
    #expect(other.status == 0, "\(other.error)")
    #expect(try server.requests(mine.id).isEmpty)
    #expect(try server.requests(theirs.id) == ["Theirs"])
    let own = try await server.ssh(key: try server.keyFile(mine), [], try Self.request("Mine").command)
    #expect(own.status == 0, "\(own.error)")
    #expect(try server.requests(mine.id) == ["Mine"])
  }

  @Test(.timeLimit(.minutes(3)))
  func everyPairingCommandRemovesAnExpiredWindowsKeyEvenWhenItIsRefused() async throws {
    let server = try await startServer()
    defer { server.stop() }
    let commands = [
      ["confirm", "not-a-window", "--code", "1"], ["cancel", "not-a-window"],
      ["start", "--address", "127.0.0.1", "--host-key-file", "/nonexistent"],
    ]
    for command in commands {
      let expired = try server.start(now: Date() - 301)
      #expect(server.pairingLine(expired.id) != nil)
      let run = try await server.host.kage(["host", "device", "pair"] + command)
      #expect(run.status != 0)
      #expect(server.pairingLine(expired.id) == nil, "\(command)")
    }
  }

  @Test
  func anExpiredWindowIsSaidToHaveClosedWhenConfirmedAndCancelledWithoutAnError() async throws {
    let server = try await startServer()
    defer { server.stop() }
    let confirmed = try server.start(now: Date() - 301)
    let confirm = try await server.host.kage(
      ["host", "device", "pair", "confirm", confirmed.id.uuidString, "--code", "000000"])
    #expect(confirm.status != 0)
    let closed = try #require(DevicePairingProblem.windowClosed.errorDescription)
    #expect(confirm.error.contains(closed), "\(confirm.error)")
    #expect(server.pairingLine(confirmed.id) == nil)

    let cancelled = try server.start(now: Date() - 301)
    #expect(try await server.host.kage(["host", "device", "pair", "cancel", cancelled.id.uuidString]).status == 0)
    #expect(server.pairingLine(cancelled.id) == nil)
  }

  @Test(.timeLimit(.minutes(3)))
  func theCommandLinePairsAPhoneThroughTheGate() async throws {
    let server = try await startServer()
    defer { server.stop() }
    let hostKeyFile = server.host.root.appending(path: "hostkey.pub").path(percentEncoded: false)
    let started = try await server.host.kage([
      "host", "device", "pair", "start", "--address", "127.0.0.1", "--port", String(server.port),
      "--host-key-file", hostKeyFile, "--json",
    ])
    #expect(started.status == 0, "\(started.error)")
    let reply = try #require(
      try? JSONSerialization.jsonObject(with: Data(started.output.utf8)) as? [String: String], "\(started.output)")
    let invite = try #require(reply["invite"].flatMap(DevicePairingInvite.init(text:)))
    #expect(reply["id"].flatMap(UUID.init(uuidString:)) == invite.id)
    #expect(invite.port == Int(server.port) && invite.addresses == ["127.0.0.1"])
    #expect(invite.hostKeys == [server.hostKey] && invite.user == NSUserName() && !invite.macName.isEmpty)
    #expect(started.output.split(separator: "\n").count == 1)

    let phone = try Self.request("CLI Phone")
    #expect(try await server.ssh(key: try server.keyFile(invite), [], phone.command).status == 0)
    let code = DevicePairingCode.code(pairingID: invite.id, view: phone.view, typing: phone.typing)
    let wrong = try await server.host.kage(["host", "device", "pair", "confirm", invite.id.uuidString, "--code", "x"])
    #expect(wrong.status != 0)
    #expect(try DeviceRegistry(paths: server.host.paths).devices().isEmpty)
    let confirmed = try await server.host.kage([
      "host", "device", "pair", "confirm", invite.id.uuidString, "--code", code,
    ])
    #expect(confirmed.status == 0, "\(confirmed.error)")
    let listed = try await server.host.kage(["host", "device", "list"])
    #expect(confirmed.output == listed.output && listed.output.contains("CLI Phone"))
    #expect(server.pairingLine(invite.id) == nil)

    let plain = try await server.host.kage([
      "host", "device", "pair", "start", "--address", "127.0.0.1", "--port", String(server.port),
      "--host-key-file", hostKeyFile,
    ])
    let second = try #require(DevicePairingInvite(text: plain.output.trimmingCharacters(in: .whitespacesAndNewlines)))
    #expect(server.pairingLine(second.id) != nil)
    let cancelled = try await server.host.kage(["host", "device", "pair", "cancel", second.id.uuidString])
    #expect(cancelled.status == 0, "\(cancelled.error)")
    #expect(server.pairingLine(second.id) == nil)

    let closedPort = try Self.freePort()
    let off = try await server.host.kage([
      "host", "device", "pair", "start", "--address", "127.0.0.1", "--port", String(closedPort),
      "--host-key-file", hostKeyFile,
    ])
    #expect(off.status != 0)
    #expect(off.error.contains("Remote Login is off"))
  }
}
