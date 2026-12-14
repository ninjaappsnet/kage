import ComposableArchitecture
import SwiftUI

/// What covers the app while it is locked or not in front. It shows nothing from a Mac.
struct LockView: View {
  let store: StoreOf<AppLockFeature>

  var body: some View {
    VStack(spacing: 16) {
      Image(systemName: "lock.fill")
        .font(.largeTitle)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      if store.phase == .locked, store.isOnScreen {
        if let problem = store.problem {
          Text(problem)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        Button("Unlock Kage") { store.send(.unlockTapped) }
          .buttonStyle(.borderedProminent)
          .help("Open Kage with Face ID or Touch ID")
      }
    }
    .padding()
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background { Color(uiColor: .systemBackground).ignoresSafeArea() }
  }
}
