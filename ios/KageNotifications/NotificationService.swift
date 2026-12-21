import Foundation
import UserNotifications

/// Opens a notification from a Mac with this device's key for that Mac. Anything that fails leaves Apple's fixed text.
final class NotificationService: UNNotificationServiceExtension {
  override func didReceive(
    _ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      contentHandler(request.content)
      return
    }
    let shown = PushNotificationText.shown(content.userInfo) { try PushKeys.live?.all() ?? [] }
    content.title = shown.title
    content.subtitle = ""
    content.body = shown.body
    var userInfo = content.userInfo
    userInfo[PushNotificationText.sealedKey] = nil
    userInfo.merge(shown.userInfo) { $1 }
    content.userInfo = userInfo
    content.threadIdentifier = shown.tab?.uuidString ?? ""
    contentHandler(content)
  }
}
