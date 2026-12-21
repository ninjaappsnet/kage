import Foundation
import Security
import Synchronization

@testable import KageMobileKit

final class MemoryPushKeychain: Sendable {
  private struct Contents {
    var items: [PushKeychainItem] = []
    var problem: DeviceKeyStoreError?
  }

  private let contents = Mutex(Contents())

  var items: [PushKeychainItem] { contents.withLock { $0.items } }

  func fail(with problem: DeviceKeyStoreError?) { contents.withLock { $0.problem = problem } }

  var client: PushKeychain {
    PushKeychain(
      readAll: { service, group in
        try self.use { items in
          Dictionary(
            uniqueKeysWithValues: items.filter { $0.service == service && $0.group == group }.map {
              ($0.account, $0.data)
            })
        }
      },
      write: { item in
        try self.use { items in
          items.removeAll { $0.service == item.service && $0.account == item.account && $0.group == item.group }
          items.append(item)
        }
      },
      delete: { service, account, group in
        try self.use { items in
          items.removeAll { $0.service == service && $0.account == account && $0.group == group }
        }
      })
  }

  private func use<Value: Sendable>(_ action: (inout [PushKeychainItem]) throws -> Value) throws -> Value {
    try contents.withLock { contents in
      if let problem = contents.problem { throw problem }
      return try action(&contents.items)
    }
  }
}
