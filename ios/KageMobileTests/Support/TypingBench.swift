import CryptoKit
import Foundation
import NIOCore
import NIOPosix
import NIOSSH
import Testing

@testable import KageMobileKit

/// A Mac whose only answer to a typing connection is a shell script.
struct ScriptedTypingGate {
  let mac: KageE2E
  let key = P256.Signing.PrivateKey()

  init() throws { mac = try KageE2E() }

  var asked: URL {
    mac.folder.appending(path: "asked-\(KageE2E.fingerprint(key.publicKey).suffix(8).filter(\.isLetter))")
  }

  func open(
    _ script: String, options: String = "restrict,pty", limits: KageSSH.Limits = KageSSH.Limits(),
    unanswered: TimeAmount = MacLink.longestUnanswered, through relay: StallingRelay? = nil,
    sendBuffer: Int32? = 16_384,
    heartbeat: TimeAmount = LinkHeartbeat.interval
  ) async throws -> MacLink {
    let file = marker()
    try Data("echo \"$SSH_ORIGINAL_COMMAND\" >>\(asked.path)\n\(script)\n".utf8).write(to: file)
    try mac.authorize(key.publicKey, command: "exec sh \(file.path)", options: options)
    let endpoint = MacEndpoint(
      addresses: ["127.0.0.1"], port: relay?.port ?? mac.port, user: mac.user, hostKeys: [try mac.hostKey])
    guard relay != nil else {
      return try await MacLink.open(
        endpoint, key: NIOSSHPrivateKey(p256Key: key), limits: limits, unanswered: unanswered)
    }
    let dialer = HostDialer(
      endpoint, key: NIOSSHPrivateKey(p256Key: key), limits: limits, threads: MultiThreadedEventLoopGroup.singleton,
      willSign: {})
    let connection = try await dialer.connect()
    if let sendBuffer {
      try await connection.channel.setOption(ChannelOptions.socketOption(.so_sndbuf), value: sendBuffer).get()
    }
    return try await MacLink.adopt(connection, heartbeat: heartbeat, unanswered: unanswered)
  }

  func requests() -> [String] {
    ((try? String(contentsOf: asked, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
  }

  func marker() -> URL { mac.folder.appending(path: "gate-\(UUID().uuidString)") }

  func exists(_ file: URL, within seconds: Double = 20) async -> Bool {
    await FileWatch.until(mac.folder, within: seconds) { FileManager.default.fileExists(atPath: file.path) }
  }
}

extension PairedPhone {
  func typingLink() async throws -> MacLink { try await MacLink.open(mac.endpoint, key: keys.typing.signingKey) }
}

extension LiveSession {
  func hasReceived(_ input: Data, within seconds: Double = 20) async -> Bool {
    await note("input", within: seconds) { $0 == input }
  }

  func hasSize(_ size: TerminalSize, within seconds: Double = 20) async -> Bool {
    let line = "\(size.rows) \(size.columns)"
    return await note("sizes", within: seconds) {
      String(bytes: $0, encoding: .utf8)?.split(separator: "\n").last == line[...]
    }
  }

  func linesPrinted() -> Int {
    let count = try? String(contentsOf: noteFile("printed"), encoding: .utf8)
    return count.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
  }

  func hasPrinted(_ lines: Int, within seconds: Double) async -> Bool {
    await FileWatch.until(noteFile("printed"), within: seconds) { linesPrinted() >= lines }
  }

  private func note(
    _ kind: String, within seconds: Double, _ matches: @escaping @Sendable (Data) -> Bool
  ) async -> Bool {
    let file = noteFile(kind)
    return await FileWatch.until(file, within: seconds) { (try? Data(contentsOf: file)).map(matches) == true }
  }
}

extension ZmxBench.Report {
  var sizesTaken: [[Int]] { sizes.reduce(into: []) { if $0.last != $1 { $0.append($1) } } }
}

extension TerminalSize {
  var asColumnsAndRows: [Int] { [columns, rows] }
}
