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
  /// The Mac was paired again after it took the registration, so it may hold a record without it: register again.
  var registersAgain: Bool?

  /// What pairing again leaves: an On is registered again, an owed Off stays owed.
  var pairedAgain: PairedMacPush {
    var push = self
    if told != nil, !isTurningOff { push.registersAgain = true }
    return push
  }
}

/// One Mac's notifications as the app knows them: the key from the shared item, what the Mac was told from its record.
public struct PushRecord: Equatable, Sendable {
  var key: PushKey
  var told: PushTold?
  var isTurningOff = false
  var registersAgain = false

  init(key: PushKey, push: PairedMacPush? = nil) {
    self.key = key
    told = push?.told
    isTurningOff = push?.isTurningOff ?? false
    registersAgain = push?.registersAgain ?? false
  }

  var mac: UUID { key.mac }
  var publicKey: Data { key.publicKey }
  var push: PairedMacPush {
    PairedMacPush(told: told, isTurningOff: isTurningOff, registersAgain: registersAgain ? true : nil)
  }

  func address(token: Data, environment: DevicePushEnvironment) -> DevicePushAddress? {
    key.address(token: token, environment: environment)
  }
}

/// Reads and keeps the push records: the keys in the item the notification part reads, the rest in the paired-Mac
/// list.
struct PushRecords: Sendable {
  var keys: PushKeys
  var macs: PairedMacList

  func all() throws -> [PushRecord] {
    let pushes = Dictionary(try macs.macs().map { ($0.id, $0.push) }) { first, _ in first }
    return try keys.all().map { PushRecord(key: $0, push: pushes[$0.mac] ?? nil) }
  }

  func record(for mac: UUID) throws -> PushRecord? { try all().first { $0.mac == mac } }

  /// The Mac's record, with a key made when it has none.
  func make(for mac: UUID) throws -> PushRecord {
    let key = try keys.make(for: mac)
    return PushRecord(key: key, push: try macs.macs().first { $0.id == mac }?.push)
  }

  func save(_ record: PushRecord) throws { try macs.setPush(record.push, for: record.mac) }

  func remove(_ mac: UUID) throws {
    try keys.remove(mac)
    try macs.setPush(nil, for: mac)
  }
}
