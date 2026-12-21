import ComposableArchitecture
import Foundation
import UIKit
import UserNotifications

public enum PushPermission: Equatable, Sendable {
  case notAsked
  case allowed
  case refused
}

/// What the app asks iOS about notifications.
struct PushNotificationsClient: Sendable {
  var permission: @Sendable () async -> PushPermission
  /// Shows iOS's question. True when the person allowed notifications.
  var askPermission: @Sendable () async throws -> Bool
  /// Asks Apple for this app's token; it comes back through the app delegate.
  var askForToken: @Sendable () async -> Void
  var environment: @Sendable () -> DevicePushEnvironment
}

extension PushNotificationsClient: DependencyKey {
  static let liveValue = PushNotificationsClient(
    permission: {
      switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
      case .authorized, .provisional, .ephemeral: .allowed
      case .denied: .refused
      case .notDetermined: .notAsked
      @unknown default: .notAsked
      }
    },
    askPermission: { try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) },
    askForToken: { await MainActor.run { UIApplication.shared.registerForRemoteNotifications() } },
    environment: {
      let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }
      #if targetEnvironment(simulator)
        return PushEnvironmentReading.environment(profile: profile, isSimulator: true)
      #else
        return PushEnvironmentReading.environment(profile: profile, isSimulator: false)
      #endif
    })

  static let testValue = PushNotificationsClient(
    permission: { .notAsked },
    askPermission: {
      reportIssue("PushNotificationsClient.askPermission")
      return false
    },
    askForToken: {},
    environment: { .development })
}

extension PushKeys: DependencyKey {
  static let liveValue = PushKeys.live ?? PushKeys(keychain: .live, service: liveService, group: "")

  static let testValue = PushKeys(
    keychain: PushKeychain(
      readAll: { _, _ in [:] }, write: { _ in reportIssue("PushKeychain.write") }, delete: { _, _, _ in }),
    service: "test", group: "test")
}

extension DependencyValues {
  var pushKeys: PushKeys {
    get { self[PushKeys.self] }
    set { self[PushKeys.self] = newValue }
  }

  var pushNotifications: PushNotificationsClient {
    get { self[PushNotificationsClient.self] }
    set { self[PushNotificationsClient.self] = newValue }
  }
}

/// Which of Apple's two services a token of this build belongs to: the one its provisioning profile names. An App
/// Store build has no profile and gets production, a Simulator build has none and gets development.
enum PushEnvironmentReading {
  private static let start = Data("<?xml".utf8)
  private static let end = Data("</plist>".utf8)

  static func environment(profile: Data?, isSimulator: Bool) -> DevicePushEnvironment {
    guard let profile else { return isSimulator ? .development : .production }
    guard let opening = profile.range(of: start),
      let closing = profile.range(of: end, in: opening.upperBound..<profile.endIndex),
      let plist = try? PropertyListSerialization.propertyList(
        from: profile[opening.lowerBound..<closing.upperBound], format: nil) as? [String: Any],
      let entitlements = plist["Entitlements"] as? [String: Any],
      let named = entitlements["aps-environment"] as? String
    else { return .production }
    return DevicePushEnvironment(rawValue: named) ?? .production
  }
}
