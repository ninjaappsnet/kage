import SwiftUI

/// The menu of the tab on screen, in the bar above its session.
struct SessionTabMenu: ToolbarContent {
  let isListed: Bool
  let onClose: () -> Void

  var body: some ToolbarContent {
    ToolbarItem(placement: .primaryAction) {
      if isListed {
        Menu("Tab Options", systemImage: "ellipsis.circle") {
          Button("Close Tab", systemImage: "xmark", role: .destructive, action: onClose)
            .help("Close this tab on the Mac")
        }
        .help("Options for this tab")
      }
    }
  }
}
