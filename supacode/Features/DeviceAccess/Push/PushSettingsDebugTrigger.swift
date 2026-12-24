import ComposableArchitecture
import SwiftUI

/// Debug builds only: `devices:push-file:<path>`, `devices:push-team:<id>`, `devices:push-add`,
/// `devices:push-remove`, `devices:window-height:<points>`, `devices:window-width:<points>` and `devices:scroll-end`
/// from the dev sandbox.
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
          case "scroll-end": scrollSettingsToTheEnd()
          default: break
          }
        }
    #else
      content
    #endif
  }

  #if DEBUG
    private func scrollSettingsToTheEnd() {
      for window in NSApp.windows where window.identifier?.rawValue.contains(WindowID.settings) == true {
        var views = [window.contentView].compactMap(\.self)
        while let view = views.popLast() {
          views += view.subviews
          guard let scroll = view as? NSScrollView, let document = scroll.documentView else { continue }
          let end = max(document.frame.height - scroll.contentView.bounds.height, 0)
          scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? end : 0))
          scroll.reflectScrolledClipView(scroll.contentView)
        }
      }
    }

    private func resizeSettings(width: Double? = nil, height: Double? = nil) {
      for window in NSApp.windows where window.identifier?.rawValue.contains(WindowID.settings) == true {
        let size = NSSize(width: width ?? window.frame.width, height: height ?? window.frame.height)
        window.setFrame(NSRect(origin: NSPoint(x: window.frame.minX, y: 0), size: size), display: true)
      }
    }
  #endif
}
