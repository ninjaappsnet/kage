import Foundation
import Security
import Synchronization

@testable import KageMobileKit

final class MemoryMacsKeychain: Sendable {
  private struct Contents {
    var items: [DeviceKeychainItem] = []
    var problem: DeviceKeyStoreError?
  }

  private let contents = Mutex(Contents())

  var items: [DeviceKeychainItem] { contents.withLock { $0.items } }

  func fail(with problem: DeviceKeyStoreError?) { contents.withLock { $0.problem = problem } }

  func put(_ item: DeviceKeychainItem) { contents.withLock { $0.items.append(item) } }

  var client: PairedMacsKeychain {
    PairedMacsKeychain(
      read: { service, account in
        try self.use { items in items.first { $0.service == service && $0.account == account }?.data }
      },
      add: { item in
        try self.use { items in
          guard Self.index(of: item, in: items) == nil else { throw DeviceKeyStoreError.keychain(errSecDuplicateItem) }
          items.append(item)
        }
      },
      update: { item in
        try self.use { items in
          guard let index = Self.index(of: item, in: items) else {
            throw DeviceKeyStoreError.keychain(errSecItemNotFound)
          }
          items[index] = item
        }
      },
      delete: { service, account in
        try self.use { items in items.removeAll { $0.service == service && $0.account == account } }
      })
  }

  private static func index(of item: DeviceKeychainItem, in items: [DeviceKeychainItem]) -> Int? {
    items.firstIndex { $0.service == item.service && $0.account == item.account }
  }

  private func use<Value: Sendable>(_ action: (inout [DeviceKeychainItem]) throws -> Value) throws -> Value {
    try contents.withLock { contents in
      if let problem = contents.problem { throw problem }
      return try action(&contents.items)
    }
  }
}
