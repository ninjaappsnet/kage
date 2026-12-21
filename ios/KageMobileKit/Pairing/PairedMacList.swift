import ComposableArchitecture
import Foundation
import Security
import Synchronization

/// The Macs this device is paired with, kept in one Keychain item that only this device can read, while it is unlocked.
public struct PairedMacList: Sendable {
  public static let liveService = "net.ninjaapps.kage.mobile.paired-macs"
  static let account = "macs"

  private static let turn = Mutex(())

  public var keychain: PairedMacsKeychain
  public var service: String

  public init(keychain: PairedMacsKeychain = .live, service: String = liveService) {
    self.keychain = keychain
    self.service = service
  }

  public func macs() throws -> [PairedMac] {
    try stored().macs
  }

  /// Adds a Mac and returns it as stored: one that was paired before keeps its id, its place and what this device told
  /// it about notifications.
  public func add(_ mac: PairedMac) throws -> PairedMac {
    try change { macs in
      guard let index = macs.firstIndex(where: { $0.isSameMac(as: mac) }) else {
        macs.append(mac)
        return mac
      }
      var again = mac
      again.id = macs[index].id
      again.push = macs[index].push?.pairedAgain
      macs[index] = again
      return again
    }
  }

  public func remove(_ id: PairedMac.ID) throws {
    try change { macs in macs.removeAll { $0.id == id } }
  }

  /// Keeps what this device told a Mac about its notifications in that Mac's record; a Mac no longer listed is left
  /// alone.
  public func setPush(_ push: PairedMacPush?, for id: PairedMac.ID) throws {
    try change { macs in
      guard let index = macs.firstIndex(where: { $0.id == id }) else { return }
      macs[index].push = push
    }
  }

  private func stored() throws -> (isThere: Bool, macs: [PairedMac]) {
    guard let data = try keychain.read(service, Self.account) else { return (false, []) }
    do {
      return (true, try JSONDecoder().decode([PairedMac].self, from: data))
    } catch {
      SupaLogger("PairedMacs").error("The stored list of Macs couldn't be decoded.")
      return (true, [])
    }
  }

  private func change<Value>(_ edit: (inout [PairedMac]) -> Value) throws -> Value {
    try Self.turn.withLock { _ in
      var (isThere, macs) = try stored()
      let value = edit(&macs)
      guard !macs.isEmpty else {
        try keychain.delete(service, Self.account)
        return value
      }
      let item = DeviceKeychainItem(
        service: service, account: Self.account, data: try JSONEncoder().encode(macs),
        accessibility: kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
      let write = isThere ? keychain.update : keychain.add
      try write(item)
      return value
    }
  }
}

extension PairedMacList: DependencyKey {
  public static let liveValue = PairedMacList()
  public static let testValue = PairedMacList(
    keychain: PairedMacsKeychain(
      read: unimplemented("PairedMacsKeychain.read"), add: unimplemented("PairedMacsKeychain.add"),
      update: unimplemented("PairedMacsKeychain.update"), delete: unimplemented("PairedMacsKeychain.delete")),
    service: "test")
}

extension DependencyValues {
  public var pairedMacList: PairedMacList {
    get { self[PairedMacList.self] }
    set { self[PairedMacList.self] = newValue }
  }
}
