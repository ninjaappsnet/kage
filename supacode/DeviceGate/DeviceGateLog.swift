import Darwin
import Foundation

nonisolated struct DeviceGateLog: Sendable {
  static let largestFile = 5 << 20
  static let longestTarget = 300

  nonisolated enum Event: String, Codable, Sendable {
    case connected
    case action
    case refused
  }

  nonisolated struct Entry: Codable, Equatable, Sendable {
    var time: String
    var device: String
    var deviceID: String
    var access: String
    var event: Event
    var from: String?
    var action: String?
    var target: String?
    var reason: String?
  }

  nonisolated enum Problem: Error, Sendable { case unwritable }

  static let pairingAccess = "pairing"

  var url: URL
  var device: String
  var deviceID: UUID
  var access: String
  var from: String?
  var now: @Sendable () -> Date = { Date() }

  func connected() throws { try write(.connected) }

  func action(_ name: String, target: String? = nil) throws { try write(.action, action: name, target: target) }

  func refused(_ reason: String, action: String? = nil) throws { try write(.refused, action: action, reason: reason) }

  private func write(_ event: Event, action: String? = nil, target: String? = nil, reason: String? = nil) throws {
    let entry = Entry(
      time: now().ISO8601Format(), device: device, deviceID: deviceID.uuidString.lowercased(), access: access,
      event: event, from: from, action: action, target: target.map { String($0.prefix(Self.longestTarget)) },
      reason: reason)
    let line = try JSONEncoder().encode(entry) + Data("\n".utf8)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    rotateIfFull()
    let descriptor = open(
      url.path(percentEncoded: false), O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw Problem.unwritable }
    defer { close(descriptor) }
    let written = line.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    guard written == line.count else { throw Problem.unwritable }
  }

  private func rotateIfFull() {
    let path = url.path(percentEncoded: false)
    var info = stat()
    guard lstat(path, &info) == 0, info.st_size > Self.largestFile else { return }
    rename(path, path + ".1")
  }
}
