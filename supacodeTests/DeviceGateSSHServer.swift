import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
struct DeviceGateSSHServer {
  nonisolated static let ssh = URL(filePath: "/usr/bin/ssh")

  let host: DeviceGateHost
  let device: PairedDevice
  let port: UInt16
  let stopServing: () -> Void

  func stop() {
    stopServing()
    host.shutdown()
  }

  func keyPath(_ access: DeviceAccess) -> String {
    host.root.appending(path: access.rawValue).path(percentEncoded: false)
  }

  func arguments(_ access: DeviceAccess, _ extra: [String] = [], control: String = "none") -> [String] {
    [
      "-F", "/dev/null", "-i", keyPath(access), "-o", "Port=\(port)", "-o", "IdentitiesOnly=yes",
      "-o", "IdentityAgent=none", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
      "-o", "BatchMode=yes", "-o", "ControlPath=\(control)", "-o", "LogLevel=ERROR",
    ] + extra
  }

  func controlPath(_ name: String) -> String {
    host.root.appending(path: name).path(percentEncoded: false)
  }

  func sharedConnection(
    _ access: DeviceAccess, _ name: String, _ extra: [String] = [], lifetime: Double = 180
  ) async throws -> DeviceGateStream {
    let stream = try DeviceGateStream(
      Self.ssh,
      arguments(access, ["-M", "-N", "-o", "ControlPersist=no"] + extra, control: controlPath(name)) + ["127.0.0.1"],
      environment: host.processEnvironment(), lifetime: lifetime)
    var isReady = false
    for _ in 0..<200 where !isReady {
      let check = try await host.run(
        Self.ssh, arguments(access, ["-O", "check"], control: controlPath(name)) + ["127.0.0.1"])
      isReady = check.status == 0
    }
    try #require(isReady)
    return stream
  }

  func remove() async throws -> ContinuousClock.Instant {
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let start = ContinuousClock.now
    let removal = try DeviceGateStream(
      cli, ["host", "device", "remove", device.id.uuidString], environment: host.processEnvironment())
    #expect(await removal.exitStatus() == 0)
    return start
  }

  func ssh(_ access: DeviceAccess, _ extra: [String] = [], _ command: String...) async throws -> DeviceGateRun {
    try await host.run(Self.ssh, arguments(access, extra) + ["127.0.0.1"] + command)
  }

  static func start(
    adding variables: [String: String] = [:], _ start: SSHDStart = .listens, at address: OwnAddress = .loopback
  ) async throws -> DeviceGateSSHServer {
    let host = try DeviceGateHost()
    let root = host.root
    for (name, kind) in [("hostkey", "ed25519"), ("view", "ecdsa"), ("typing", "ecdsa")] {
      let made = try await host.run(
        URL(filePath: "/usr/bin/ssh-keygen"),
        ["-q", "-t", kind, "-N", "", "-f", root.appending(path: name).path(percentEncoded: false)])
      try #require(made.status == 0, "\(made.error)")
    }
    let keys = try ["view", "typing"].map {
      try String(contentsOf: root.appending(path: $0 + ".pub"), encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let added = try await host.kage([
      "host", "device", "add", "--name", "Test Phone", "--view-key", keys[0], "--typing-key", keys[1],
    ])
    try #require(added.status == 0, "\(added.error)")
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let device = try #require(try? decoder.decode(PairedDevice.self, from: Data(added.output.utf8)))

    let port = try Self.freePort()
    let environment = host.environment.merging(variables) { _, new in new }.filter { $0.key != "SSH_CONNECTION" }
      .map { "\($0.key)=\($0.value)" }
    let config = """
      Port \(port)
      \(address.listens.map { "ListenAddress \($0)" }.joined(separator: "\n"))
      HostKey \(root.appending(path: "hostkey").path(percentEncoded: false))
      PidFile none
      LogLevel QUIET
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
    let stopServing = try serve(configURL, address.listens, port, start)
    var isListening = false
    for _ in 0..<200 where !isListening {
      let probe = try await host.run(
        URL(filePath: "/usr/bin/nc"), ["-z", "-w", "1", address.client, String(port)])
      isListening = probe.status == 0
    }
    try #require(isListening)
    return DeviceGateSSHServer(host: host, device: device, port: port, stopServing: stopServing)
  }

  private static func serve(
    _ config: URL, _ addresses: [String], _ port: UInt16, _ start: SSHDStart
  ) throws -> () -> Void {
    if start == .isHandedTheConnection {
      return try ConnectionHandingSSHD(config: config, addresses, port: port).stop
    }
    let process = Process()
    process.executableURL = URL(filePath: "/usr/sbin/sshd")
    process.arguments = ["-D", "-e", "-f", config.path(percentEncoded: false)]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    return { if process.isRunning { process.terminate() } }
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
}
