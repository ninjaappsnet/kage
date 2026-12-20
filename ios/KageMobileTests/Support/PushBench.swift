import Foundation
import Synchronization

@testable import KageMobileKit

/// iOS's side of notifications as a test plays it, and the push keys in memory.
final class PushBench: Sendable {
  private struct Script {
    var permission = PushPermission.notAsked
    var answer = true
    var asked = 0
    var tokensAsked = 0
    var environment = DevicePushEnvironment.development
  }

  let keychain = MemoryPushKeychain()
  private let script = Mutex(Script())

  var keys: PushKeys { PushKeys(keychain: keychain.client, service: "test", group: "shared") }
  var asked: Int { script.withLock { $0.asked } }
  var tokensAsked: Int { script.withLock { $0.tokensAsked } }

  func answers(_ isAllowed: Bool) { script.withLock { $0.answer = isAllowed } }

  func environment(_ environment: DevicePushEnvironment) { script.withLock { $0.environment = environment } }

  /// A key for the Mac, as a launch before this one left it.
  @discardableResult
  func stored(_ mac: PairedMac, told token: Data?, _ environment: DevicePushEnvironment = .development) throws
    -> PushKey
  {
    var key = try keys.make(for: mac.id)
    key.told = token.map { PushKey.Told(token: $0, environment: environment) }
    try keys.save(key)
    return key
  }

  var client: PushNotificationsClient {
    PushNotificationsClient(
      permission: { self.script.withLock { $0.permission } },
      askPermission: {
        self.script.withLock { script in
          script.asked += 1
          script.permission = script.answer ? .allowed : .refused
          return script.answer
        }
      },
      askForToken: { self.script.withLock { $0.tokensAsked += 1 } },
      environment: { self.script.withLock { $0.environment } })
  }
}

extension Data {
  static func token(_ byte: UInt8) -> Data { Data(repeating: byte, count: 32) }
}

extension TypingPhone {
  func pushSettings(_ mac: PairedMac) -> PushSettingsContent { PushSettingsContent(state.projects, mac: mac.id) }

  func push(_ action: PushAction) async { await send(.projects(.push(action))) }

  /// Lets the typing connection the app asked for open, ending the one it told to close first.
  func letTypingConnect() async {
    if typing.connection?.isToldToClose == true { await after { typing.end() } }
    if typing.connection?.stage != .open { await after { typing.accept() } }
  }

  func register(_ token: Data, _ place: DevicePushEnvironment = .development, key: PushKey?) -> DeviceGateRequest? {
    guard let key, let address = DevicePushAddress(token: token, environment: place, publicKey: key.publicKey)
    else { return nil }
    return .push(.register(address))
  }
}
