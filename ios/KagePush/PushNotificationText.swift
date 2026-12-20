import Foundation

/// What iOS shows of a notification from a Mac, and which tab a tap on it opens.
public enum PushNotificationText {
  struct Shown: Equatable, Sendable {
    var title = ""
    var body = DevicePushBody.fixedText
    var mac: UUID?
    var tab: UUID?
  }

  public struct Tap: Equatable, Sendable {
    var mac: UUID
    var tab: UUID
  }

  static let sealedKey = "kage"
  static let macKey = "kage-mac"
  static let tabKey = "kage-tab"

  /// Tries every Mac's key: the message doesn't say which Mac sealed it. Whatever fails shows the fixed text alone.
  static func shown(_ userInfo: [AnyHashable: Any], keys: () throws -> [PushKey]) -> Shown {
    guard let text = userInfo[sealedKey] as? String, let sealed = Data(base64Encoded: text), let keys = try? keys()
    else { return Shown() }
    for key in keys {
      guard let message = key.opens(sealed) else { continue }
      return Shown(title: message.title, body: message.text, mac: key.mac, tab: message.tab)
    }
    return Shown()
  }

  static func tap(_ userInfo: [AnyHashable: Any]) -> Tap? {
    guard let mac = (userInfo[macKey] as? String).flatMap(UUID.init(uuidString:)),
      let tab = (userInfo[tabKey] as? String).flatMap(UUID.init(uuidString:))
    else { return nil }
    return Tap(mac: mac, tab: tab)
  }
}

extension PushNotificationText.Shown {
  /// What the notification carries for a tap.
  var userInfo: [String: String] {
    guard let mac, let tab else { return [:] }
    return [PushNotificationText.macKey: mac.uuidString, PushNotificationText.tabKey: tab.uuidString]
  }
}
