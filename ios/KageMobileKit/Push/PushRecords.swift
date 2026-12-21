import ComposableArchitecture
import Foundation

/// The token and environment a Mac was last told, and took.
public struct PushTold: Codable, Equatable, Sendable {
  var token: Data
  var environment: DevicePushEnvironment
}

/// What this device told a Mac about its notifications, kept in the Mac's record in the paired-Mac list.
public struct PairedMacPush: Codable, Equatable, Sendable {
  var told: PushTold?
  /// Turning off couldn't be told to that Mac yet.
  var isTurningOff = false
}

/// One Mac's notifications as the app knows them: the key from the shared item, what the Mac was told from its record.
public struct PushRecord: Equatable, Sendable {
  var key: PushKey
  var told: PushTold?
  var isTurningOff = false

  init(key: PushKey, push: PairedMacPush? = nil) {
    self.key = key
    told = push?.told
    isTurningOff = push?.isTurningOff ?? false
  }

  var mac: UUID { key.mac }
  var publicKey: Data { key.publicKey }
  var push: PairedMacPush { PairedMacPush(told: told, isTurningOff: isTurningOff) }

  func address(token: Data, environment: DevicePushEnvironment) -> DevicePushAddress? {
    key.address(token: token, environment: environment)
  }
}

/// Reads and keeps the push records: the keys in the item the notification part reads, the rest in the paired-Mac
/// list. A key whose Mac record has no push state (an older app rewrote the list) owes that Mac an "off".
struct PushRecords: Sendable {
  var keys: PushKeys
  var macs: PairedMacList

  func all() throws -> [PushRecord] {
    let pushes = Dictionary(try macs.macs().compactMap { mac in mac.push.map { (mac.id, $0) } }) { first, _ in first }
    return try keys.all().map { PushRecord(key: $0, push: pushes[$0.mac] ?? Self.owedOff) }
  }

  private static let owedOff = PairedMacPush(told: nil, isTurningOff: true)
  private static let turningOn = PairedMacPush(told: nil, isTurningOff: false)

  func record(for mac: UUID) throws -> PushRecord? { try all().first { $0.mac == mac } }

  /// The Mac's record, with a key made when it has none. A Mac with no push state gets a turn-on record before its
  /// key, so a key with no record can only be left by an older app.
  func make(for mac: UUID) throws -> PushRecord {
    let stored = try macs.macs().first { $0.id == mac }?.push
    if stored == nil { try macs.setPush(Self.turningOn, for: mac) }
    let key = try keys.make(for: mac)
    return PushRecord(key: key, push: stored ?? Self.turningOn)
  }

  func save(_ record: PushRecord) throws { try macs.setPush(record.push, for: record.mac) }

  func remove(_ mac: UUID) throws {
    try keys.remove(mac)
    try macs.setPush(nil, for: mac)
  }
}
