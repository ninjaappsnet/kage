import ComposableArchitecture
import Foundation

extension AppFeature {
  /// The Mac and tab a notification is about, when this device could read it.
  public static func notificationTap(_ userInfo: [AnyHashable: Any]) -> PushNotificationText.Tap? {
    PushNotificationText.tap(userInfo)
  }

  /// False for the chat on screen while the app is open.
  public static func showsNotification(_ tap: PushNotificationText.Tap?, in state: State) -> Bool {
    PushOpen.isShownNow(tap, in: state.projects)
  }
}
