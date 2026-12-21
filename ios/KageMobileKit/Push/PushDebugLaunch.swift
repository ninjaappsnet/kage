#if DEBUG
  import ComposableArchitecture
  import Foundation
  import UIKit
  import UserNotifications

  /// Shows the notification settings, a tap on a notification or one as iOS shows it when the app starts, so that a
  /// script can take pictures of them without tapping.
  public enum PushDebugLaunch {
    /// "settings", "on", "open|<tab>", "gone-mac", "notify|<tab>|<kind>" for a notification as the extension makes
    /// it, 5 seconds later, or "seal|<tab>" for what a Mac would send, put on the pasteboard for `simctl push`; both
    /// sealed for the key the Mac has, else a new one.
    static let key = "KageDebugPush"

    @MainActor
    public static func deliver(to store: StoreOf<AppFeature>) async {
      do { try await deliverRequested(to: store) } catch { return }
    }

    @MainActor
    private static func deliverRequested(to store: StoreOf<AppFeature>) async throws {
      let parts = (ProcessInfo.processInfo.environment[key] ?? "").split(separator: "|").map(String.init)
      guard let what = parts.first else { return }
      for await projects in store.publisher.projects.values {
        guard projects.push.isRead, let mac = projects.shownMacs.first, mac.snapshot != nil else { continue }
        switch what {
        case "settings":
          store.send(.projects(.push(.settingsShown(mac.id))))
        case "on":
          store.send(.projects(.push(.settingsShown(mac.id))))
          store.send(.projects(.push(.switchChanged(mac.id, true))))
        case "open":
          guard let tab = parts.dropFirst().first.flatMap(UUID.init(uuidString:)) else { return }
          store.send(.projects(.push(.opened(PushNotificationText.Tap(mac: mac.id, tab: tab)))))
        case "gone-mac":
          store.send(.projects(.push(.opened(PushNotificationText.Tap(mac: UUID(), tab: UUID())))))
        case "notify":
          guard let tab = parts.dropFirst().first.flatMap(UUID.init(uuidString:)),
            let key = try projects.push.keys[mac.id]?.key ?? PushKeys.live?.make(for: mac.id)
          else { return }
          let kind = parts.dropFirst(2).first.flatMap(DevicePushKind.init(rawValue:)) ?? .question
          await notify(sample(kind, tab: tab), sealedFor: key)
        case "seal":
          guard let tab = parts.dropFirst().first.flatMap(UUID.init(uuidString:)),
            let key = try projects.push.keys[mac.id]?.key ?? PushKeys.live?.make(for: mac.id)
          else { return }
          UIPasteboard.general.string = try simulatorPayload(sample(.question, tab: tab), sealedFor: key)
        default:
          return
        }
        return
      }
    }

    private static func sample(_ kind: DevicePushKind, tab: UUID) -> DevicePushMessage {
      let text =
        switch kind {
        case .question: "Should the greeting use the person's first name, or stay as it is?"
        case .permission: "Bash: swift test --filter GreetingTests"
        case .finished: "The greeting now says hello by first name, and the two tests for it pass."
        case .failed: "API Error: the server couldn't be reached."
        }
      return DevicePushMessage(kind: kind, tab: tab, title: "app · make the greeting friendlier", text: text)
    }

    private static func simulatorPayload(_ message: DevicePushMessage, sealedFor key: PushKey) throws -> String? {
      let body = try DevicePushBody.sealed(message, for: key.publicKey)
      guard var payload = try JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
      payload["Simulator Target Bundle"] = Bundle.main.bundleIdentifier
      return String(bytes: try JSONSerialization.data(withJSONObject: payload), encoding: .utf8)
    }

    /// Runs the message through what the notification extension does, and shows the result as iOS would.
    private static func notify(_ message: DevicePushMessage, sealedFor key: PushKey) async {
      guard let body = try? DevicePushBody.sealed(message, for: key.publicKey),
        let userInfo = try? JSONSerialization.jsonObject(with: body) as? [AnyHashable: Any]
      else { return }
      let shown = PushNotificationText.shown(userInfo) { [key] }
      let content = UNMutableNotificationContent()
      content.title = shown.title
      content.body = shown.body
      content.userInfo = shown.userInfo
      content.threadIdentifier = shown.tab?.uuidString ?? ""
      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
      try? await UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger))
    }
  }
#endif
