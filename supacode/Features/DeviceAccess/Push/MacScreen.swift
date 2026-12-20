import AppKit
import Dependencies

/// What has to be so for a person to see one of Kage's windows. Anything unknown counts as nobody looking.
nonisolated struct MacScreen: Equatable, Sendable {
  var isKageInFront = false
  var isWindowUncovered = false
  var isDisplayAwake = false
  var isUnlocked = false

  var isSeen: Bool { isKageInFront && isWindowUncovered && isDisplayAwake && isUnlocked }

  @MainActor
  static func look(at window: NSWindow?) -> MacScreen {
    MacScreen(
      isKageInFront: NSApplication.shared.isActive,
      isWindowUncovered: window?.occlusionState.contains(.visible) == true,
      isDisplayAwake: window?.screen.flatMap(displayID).map { CGDisplayIsAsleep($0) == 0 } ?? false,
      isUnlocked: isUnlocked(CGSessionCopyCurrentDictionary() as? [String: Any])
    )
  }

  /// macOS names the lock only while it is on.
  static func isUnlocked(_ session: [String: Any]?) -> Bool {
    guard let session, session["kCGSSessionOnConsoleKey"] as? Bool == true else { return false }
    return session["CGSSessionScreenIsLocked"] as? Bool != true
  }

  private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
    screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
  }
}

nonisolated struct MacScreenClient: Sendable {
  var look: @MainActor @Sendable (NSWindow?) -> MacScreen
}

nonisolated extension MacScreenClient: TestDependencyKey {
  static let testValue = MacScreenClient(look: { _ in MacScreen() })
}

nonisolated extension DependencyValues {
  var macScreenClient: MacScreenClient {
    get { self[MacScreenClient.self] }
    set { self[MacScreenClient.self] = newValue }
  }
}
