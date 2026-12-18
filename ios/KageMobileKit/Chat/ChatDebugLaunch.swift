#if DEBUG
  import ComposableArchitecture
  import UIKit

  /// Arranges the chat shown when the app starts, so that a script can look at it without tapping.
  /// The value is "open|<step>,<step>", "up|<how many screens>" or "terminal".
  public enum ChatDebugLaunch {
    static let environmentKey = "KageDebugChat"

    @MainActor
    public static func deliver(to store: StoreOf<AppFeature>) async {
      let parts = (ProcessInfo.processInfo.environment[environmentKey] ?? "").split(separator: "|").map(String.init)
      guard let what = parts.first else { return }
      for await macs in store.publisher.projects.macs.values {
        guard let mac = macs.first(where: { $0.chat.rows != nil }) else { continue }
        let send = { store.send(.projects(.macs(.element(id: mac.id, action: $0)))) }
        switch what {
        case "open":
          for step in parts.dropFirst().first?.split(separator: ",") ?? [] { send(.chat(.stepTapped(String(step)))) }
        case "up": await scroll(up: parts.dropFirst().first.flatMap(Double.init) ?? 1)
        case "terminal": send(.faceChosen(.terminal))
        default: break
        }
        return
      }
    }

    @MainActor
    private static func scroll(up screens: Double) async {
      try? await Task.sleep(for: .seconds(1))
      let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
      guard let list = windows.lazy.compactMap({ list(in: $0) }).first else { return }
      for _ in 1...10 {
        let offset = CGPoint(x: 0, y: list.contentOffset.y - list.bounds.height * screens / 10)
        list.setContentOffset(offset, animated: false)
        try? await Task.sleep(for: .milliseconds(50))
      }
    }

    @MainActor
    private static func list(in view: UIView) -> ChatCollectionView? {
      view as? ChatCollectionView ?? view.subviews.lazy.compactMap { list(in: $0) }.first
    }
  }
#endif
