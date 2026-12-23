import ComposableArchitecture
import SwiftUI

/// Debug builds only: `devices:push-file:<path>`, `devices:push-team:<id>`, `devices:push-add`,
/// `devices:push-remove`, `devices:window-height:<points>` and `devices:window-width:<points>` from the dev sandbox.
struct PushSettingsDebugTrigger: ViewModifier {
  let store: StoreOf<PushSettingsFeature>

  func body(content: Content) -> some View {
    #if DEBUG
      content
        .onChange(of: RemoteKageFilesDebugCommands.shared.latest?.sequence) { _, _ in
          guard let command = RemoteKageFilesDebugCommands.shared.latest?.command, command.verb == "devices" else {
            return
          }
          let words = command.argument.split(separator: ":", maxSplits: 1).map(String.init)
          switch words.first {
          case "push-file": store.send(.fileChosen(.success(URL(filePath: words.last ?? ""))))
          case "push-team": store.send(.teamIDChanged(words.last ?? ""))
          case "push-add": store.send(.addTapped)
          case "push-remove": store.send(.removeKeyTapped)
          case "window-height": resizeSettings(height: Double(words.last ?? "") ?? 600)
          case "window-width": resizeSettings(width: Double(words.last ?? "") ?? 800)
          default: break
          }
        }
    #else
      content
    #endif
  }

  #if DEBUG
    private func resizeSettings(width: Double? = nil, height: Double? = nil) {
      for window in NSApp.windows where window.identifier?.rawValue.contains(WindowID.settings) == true {
        let size = NSSize(width: width ?? window.frame.width, height: height ?? window.frame.height)
        window.setFrame(NSRect(origin: NSPoint(x: window.frame.minX, y: 0), size: size), display: true)
      }
    }
  #endif
}
