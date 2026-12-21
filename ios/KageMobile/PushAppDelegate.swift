import ComposableArchitecture
import KageMobileKit
import UIKit
import UserNotifications

/// Hands Apple's token and the notifications iOS delivers to the app's store.
final class PushAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(
    _ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    if !isTesting { UNUserNotificationCenter.current().delegate = self }
    return true
  }

  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
    KageMobileApp.store.send(.projects(.push(.tokenArrived(token))))
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
    KageMobileApp.store.send(.projects(.push(.tokenFailed(error.localizedDescription))))
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    let tap = AppFeature.notificationTap(notification.request.content.userInfo)
    let isShown = await MainActor.run {
      KageMobileApp.store.withState { AppFeature.showsNotification(tap, in: $0) }
    }
    return isShown ? [.banner, .list, .sound] : []
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
  ) async {
    guard let tap = AppFeature.notificationTap(response.notification.request.content.userInfo) else { return }
    await MainActor.run { _ = KageMobileApp.store.send(.projects(.push(.opened(tap)))) }
  }
}
