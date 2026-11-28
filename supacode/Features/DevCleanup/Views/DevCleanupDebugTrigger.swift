import ComposableArchitecture
import SwiftUI

/// Debug builds in the dev sandbox only: `scripts/dev-sandbox-app.sh remote cleanup:scan`
/// runs Settings → Disk Cleanup → Scan Now, so the review can be checked
/// without Accessibility permission. Scanning only reads; nothing is deleted
/// unless someone clicks Delete in the review.
struct DevCleanupDebugTrigger: ViewModifier {
  let store: StoreOf<DevCleanupFeature>

  func body(content: Content) -> some View {
    #if DEBUG
      content
        .onAppear { RemoteKageFilesDebugCommands.shared.installIfRequested() }
        .onChange(of: RemoteKageFilesDebugCommands.shared.latest?.sequence) { _, _ in
          guard let command = RemoteKageFilesDebugCommands.shared.latest?.command,
            command.verb == "cleanup", command.argument == "scan"
          else { return }
          store.send(.scanNowTapped)
        }
    #else
      content
    #endif
  }
}
