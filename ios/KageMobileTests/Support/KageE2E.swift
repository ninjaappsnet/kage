import CryptoKit
import Darwin
import Foundation
import Synchronization
import Testing

@testable import KageMobileKit

struct KageE2E {
  let folder: URL
  let port: Int
  let user: String

  init() throws {
    let environment = ProcessInfo.processInfo.environment
    folder = URL(filePath: try #require(environment["KAGE_E2E_DIR"], "run through run-ios-tests.sh"))
    port = try #require(environment["KAGE_E2E_PORT"].flatMap(Int.init))
    user = try #require(environment["KAGE_E2E_USER"])
  }

  var hostKey: String {
    get throws {
      try String(contentsOf: folder.appending(path: "hostkey.pub"), encoding: .utf8)
        .split(separator: " ").prefix(2).joined(separator: " ")
    }
  }

  func authorize(_ key: P256.Signing.PublicKey, command: String, options: String = "restrict") throws {
    let line = "command=\"\(command)\",\(options) \(DeviceKey(publicKey: key).text)\n"
    let handle = try FileHandle(forWritingTo: folder.appending(path: "test_keys"))
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: Data(line.utf8))
  }

  func revoke(_ key: P256.Signing.PublicKey) throws {
    let file = folder.appending(path: "test_keys")
    let blob = DeviceKey(publicKey: key).blob
    let kept = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").filter { !$0.contains(blob) }
    try (kept.map { $0 + "\n" }.joined()).write(to: file, atomically: true, encoding: .utf8)
  }

  var sshdLog: String {
    (try? String(contentsOf: folder.appending(path: "sshd.log"), encoding: .utf8)) ?? ""
  }

  func timesAccepted(_ key: P256.Signing.PublicKey, since offset: Int = 0) -> Int {
    Self.timesAccepted(key, in: sshdLog.dropFirst(offset))
  }

  func waitUntilAccepted(_ key: P256.Signing.PublicKey, times: Int, within seconds: Double) async
    -> Bool
  {
    await waitForSSHDLog(within: seconds) { Self.timesAccepted(key, in: $0[...]) >= times }
  }

  func waitForSSHDLog(within seconds: Double, _ matches: @escaping @Sendable (String) -> Bool) async
    -> Bool
  {
    let log = folder.appending(path: "sshd.log")
    return await FileWatch.until(log, within: seconds) {
      matches((try? String(contentsOf: log, encoding: .utf8)) ?? "")
    }
  }

  /// Another connection than the test's own ends now, as one an earlier test left behind does: all tests share this
  /// sshd and its log.
  func anotherConnectionEnds() async throws {
    let before = Self.connectionsEnded(in: sshdLog[...])
    let other = socket(AF_INET, SOCK_STREAM, 0)
    let address = StallingRelay.address(UInt16(port))
    let isConnected = withUnsafePointer(to: address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(other, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
      }
    }
    close(other)
    try #require(isConnected)
    try #require(await waitForSSHDLog(within: 10) { Self.connectionsEnded(in: $0[...]) > before })
  }

  func openPairingWindow() async throws -> String {
    let invite = folder.appending(path: "invite")
    let failed = folder.appending(path: "window-failed")
    try? FileManager.default.removeItem(at: invite)
    try? FileManager.default.removeItem(at: failed)
    try Data().write(to: folder.appending(path: "open-window"))
    let ended = await FileWatch.until(folder, within: 60) {
      FileManager.default.fileExists(atPath: invite.path) || FileManager.default.fileExists(atPath: failed.path)
    }
    try #require(ended, "the Mac opened no pairing window within 60 s")
    if let reason = try? String(contentsOf: failed, encoding: .utf8) {
      try? FileManager.default.removeItem(at: failed)
      throw MacProblem(reason: reason.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    return try String(contentsOf: invite, encoding: .utf8)
  }

  func typeCodeAtMac(_ code: String) async throws -> String {
    let confirmed = folder.appending(path: "confirmed")
    try? FileManager.default.removeItem(at: confirmed)
    try Data(code.utf8).write(to: folder.appending(path: "phone-code"))
    let answered = await FileWatch.until(folder, within: 60) {
      FileManager.default.fileExists(atPath: confirmed.path)
    }
    try #require(answered, "the Mac didn't answer the typed code within 60 s")
    return try String(contentsOf: confirmed, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  var reasonTheMacGave: String {
    (try? String(contentsOf: folder.appending(path: "confirm.log"), encoding: .utf8)) ?? ""
  }

  func deviceIDs(withViewKey key: DeviceKey) throws -> [UUID] {
    let registry = try Data(contentsOf: folder.appending(path: "h/.kage/devices.json"))
    return try JSONDecoder().decode(DeviceList.self, from: registry).devices.filter {
      $0.viewKey == key
    }.map(\.id)
  }

  func dropConnections() async throws {
    let asked = folder.appending(path: "drop-connections")
    try Data().write(to: asked)
    let dropped = await FileWatch.until(folder, within: 60) { !FileManager.default.fileExists(atPath: asked.path) }
    try #require(dropped, "the Mac didn't drop its connections within 60 s")
  }

  func remove(_ device: UUID) async throws {
    let removed = folder.appending(path: "removed")
    try? FileManager.default.removeItem(at: removed)
    try Data(device.uuidString.utf8).write(to: folder.appending(path: "remove-device"))
    let answered = await FileWatch.until(folder, within: 60) { FileManager.default.fileExists(atPath: removed.path) }
    try #require(answered, "the Mac didn't remove the device within 60 s")
    let outcome = try String(contentsOf: removed, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    guard outcome == "removed" else { throw MacProblem(reason: outcome) }
  }

  private struct DeviceList: Decodable {
    struct Device: Decodable {
      var id: UUID
      var viewKey: DeviceKey
    }

    var devices: [Device]
  }

  private static func timesAccepted(_ key: P256.Signing.PublicKey, in log: Substring) -> Int {
    let fingerprint = fingerprint(key)
    return log.split(whereSeparator: \.isNewline)
      .count { $0.contains("Accepted publickey") && $0.contains(fingerprint) }
  }

  static func connectionsEnded(in log: Substring) -> Int {
    log.split(whereSeparator: \.isNewline).count(where: isEnding)
  }

  static func connectionEnded(of key: P256.Signing.PublicKey, in log: String) -> Bool {
    guard let port = portLastAccepted(for: key, in: log) else { return false }
    return connectionEnded(from: port, in: log)
  }

  static func connectionEnded(from port: String, in log: String) -> Bool {
    log.split(whereSeparator: \.isNewline).contains { isEnding($0) && $0.contains(port) }
  }

  static func portLastAccepted(for key: P256.Signing.PublicKey, in log: String) -> String? {
    let fingerprint = fingerprint(key)
    return log.split(whereSeparator: \.isNewline)
      .last { $0.contains("Accepted publickey") && $0.contains(fingerprint) }?
      .firstMatch(of: /port \d+/).map { String($0.output) }
  }

  private static func isEnding(_ line: Substring) -> Bool {
    let endings = [
      "Connection closed by", "Connection reset by", "ssh_dispatch_run_fatal: Connection from",
      "Read error from remote host",
    ]
    return endings.contains { line.hasPrefix($0) }
  }

  static func fingerprint(_ key: P256.Signing.PublicKey) -> String {
    let blob = Data(base64Encoded: DeviceKey(publicKey: key).blob) ?? Data()
    return "SHA256:" + Data(SHA256.hash(data: blob)).base64EncodedString().replacing("=", with: "")
  }
}

struct MacProblem: Error, CustomStringConvertible {
  var reason: String
  var description: String { reason }
}

enum FileWatch {
  static func until(_ url: URL, within seconds: Double, _ condition: @escaping @Sendable () -> Bool) async -> Bool {
    if condition() { return true }
    let descriptor = open(url.path, O_EVTONLY)
    guard descriptor >= 0 else { return false }
    let queue = DispatchQueue(label: "net.ninjaapps.kage.tests.file-watch")
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor, eventMask: [.write, .extend, .attrib, .rename, .link], queue: queue)
    source.setCancelHandler { close(descriptor) }
    return await withCheckedContinuation { continuation in
      let finished = Mutex(false)
      let finish: @Sendable (Bool) -> Void = { outcome in
        guard
          finished.withLock({ done in
            defer { done = true }
            return !done
          })
        else { return }
        source.cancel()
        continuation.resume(returning: outcome)
      }
      source.setEventHandler { if condition() { finish(true) } }
      queue.asyncAfter(deadline: .now() + seconds) { finish(condition()) }
      source.activate()
      queue.async { if condition() { finish(true) } }
    }
  }
}
