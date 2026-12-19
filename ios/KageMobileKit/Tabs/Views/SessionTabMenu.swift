import SwiftUI

/// The menu of the tab on screen, in the bar above its session.
struct SessionTabMenu: ToolbarContent {
  struct Fit {
    var isPossible: Bool
    var tapped: () -> Void
  }

  let isListed: Bool
  /// For a tab whose terminal is shown.
  var fit: Fit?
  let onClose: () -> Void

  var body: some ToolbarContent {
    ToolbarItem(placement: .primaryAction) {
      if isListed {
        Menu("Tab Options", systemImage: "ellipsis.circle") {
          if let fit {
            Button(
              "Fit to This Screen", systemImage: "arrow.down.right.and.arrow.up.left", action: fit.tapped
            )
            .disabled(!fit.isPossible)
            .help("Give the session on the Mac the size of this screen, until it is typed into on the Mac")
          }
          Button("Close Tab", systemImage: "xmark", role: .destructive, action: onClose)
            .help("Close this tab on the Mac")
        }
        .help("Options for this tab")
      }
    }
  }
}
