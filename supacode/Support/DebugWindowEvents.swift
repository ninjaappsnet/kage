import AppKit
import SupacodeSettingsShared
import SwiftUI

private nonisolated let debugWindowEventsLogger = SupaLogger("DebugWindowEvents")

/// A click or key for the sandbox's own window (`RemoteKageFilesDebugCommands`).
nonisolated enum DebugWindowEvent: Equatable {
  enum Key: Equatable {
    case up, down, left, right, returnKey, escape
    case character(String)

    init?(name: String) {
      let named: [String: Self] = [
        "up": .up, "down": .down, "left": .left, "right": .right, "return": .returnKey, "escape": .escape,
      ]
      guard !name.isEmpty else { return nil }
      self = named[name] ?? .character(name)
    }

    var code: UInt16 {
      switch self {
      case .up: 126
      case .down: 125
      case .left: 123
      case .right: 124
      case .returnKey: 36
      case .escape: 53
      case .character: 0
      }
    }

    var characters: String {
      switch self {
      case .up: "\u{F700}"
      case .down: "\u{F701}"
      case .left: "\u{F702}"
      case .right: "\u{F703}"
      case .returnKey: "\r"
      case .escape: "\u{1B}"
      case .character(let text): text
      }
    }

    var flags: NSEvent.ModifierFlags {
      switch self {
      case .up, .down, .left, .right: [.function, .numericPad]
      case .returnKey, .escape, .character: []
      }
    }
  }

  /// In points from the window's top left corner.
  case click(CGPoint, count: Int)
  case key(Key)

  static func parse(_ command: RemoteKageFilesDebugCommand) -> Self? {
    switch command.verb {
    case "click":
      let numbers = command.argument.split(separator: ",").compactMap { Double($0) }
      guard numbers.count == 2 || numbers.count == 3 else { return nil }
      return .click(CGPoint(x: numbers[0], y: numbers[1]), count: numbers.count == 3 ? Int(numbers[2]) : 1)
    case "key":
      return Key(name: command.argument).map(Self.key)
    default:
      return nil
    }
  }

  @MainActor fileprivate func events(for window: NSWindow) -> [NSEvent] {
    switch self {
    case .click(let point, let count):
      (1...max(count, 1)).flatMap { number in
        [NSEvent.EventType.leftMouseDown, .leftMouseUp].compactMap { type in
          NSEvent.mouseEvent(
            with: type, location: CGPoint(x: point.x, y: window.frame.height - point.y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: number, pressure: type == .leftMouseDown ? 1 : 0)
        }
      }
    case .key(let key):
      [NSEvent.EventType.keyDown, .keyUp].compactMap { type in
        NSEvent.keyEvent(
          with: type, location: .zero, modifierFlags: key.flags,
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
          characters: key.characters, charactersIgnoringModifiers: key.characters, isARepeat: false,
          keyCode: key.code)
      }
    }
  }
}

/// Posts clicks and keys to this app's own main window, so a sandbox can be
/// driven like a user drives it without Accessibility permission or focus.
enum DebugWindowEvents {
  static func post(_ event: DebugWindowEvent) {
    guard let window = NSApp.windows.first(where: { $0.isVisible && $0.isSurfaceableAppWindow }) else {
      debugWindowEventsLogger.warning("No window for \(event)")
      return
    }
    for posted in event.events(for: window) { NSApp.postEvent(posted, atStart: false) }
    debugWindowEventsLogger.info("Posted \(event); keyboard was at \(String(describing: window.firstResponder))")
  }
}

extension View {
  /// SwiftUI drops a click that would bring an inactive app to the front, and a
  /// sandbox never is in front. Only the sandbox in a Debug build changes that.
  func takesDebugClicksWhileInactive() -> some View {
    #if DEBUG
      allowsWindowActivationEvents(
        DebugWindowSnapshot.directory(environment: ProcessInfo.processInfo.environment) != nil ? true : nil)
    #else
      self
    #endif
  }
}
