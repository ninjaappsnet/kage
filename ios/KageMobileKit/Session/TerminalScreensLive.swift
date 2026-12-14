import ComposableArchitecture
import Foundation
import Synchronization

/// The screen each Mac's watched tab draws on, for the reducer that feeds it and the view that shows it.
final class TerminalScreens: Sendable {
  static let shared = TerminalScreens()

  private let screens = Mutex<[PairedMac.ID: TerminalScreen]>([:])

  func screen(for mac: PairedMac.ID) -> TerminalScreen {
    screens.withLock { screens in
      if let screen = screens[mac] { return screen }
      let screen = TerminalScreen()
      screens[mac] = screen
      return screen
    }
  }
}

extension TerminalScreensClient: DependencyKey {
  static let liveValue = live(.shared)

  static func live(_ screens: TerminalScreens) -> Self {
    TerminalScreensClient(
      apply: { mac, frame in screens.screen(for: mac).apply(frame) },
      clear: { mac in screens.screen(for: mac).clear() },
      bytes: { mac, input in screens.screen(for: mac).bytes(for: input) })
  }
}
