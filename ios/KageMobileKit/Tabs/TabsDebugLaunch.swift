#if DEBUG
  import ComposableArchitecture
  import Foundation

  /// Asks for a tab action when the app starts, so that a script can look at the screens without tapping.
  /// The value is "close|<tab>" or "start|<tab>", the second after opening the tab.
  public enum TabsDebugLaunch {
    static let environmentKey = "KageDebugTabs"

    @MainActor
    public static func deliver(to store: StoreOf<AppFeature>) async {
      let parts = (ProcessInfo.processInfo.environment[environmentKey] ?? "").split(separator: "|").map(String.init)
      guard parts.count == 2 else { return }
      for await macs in store.publisher.projects.macs.values {
        guard let mac = macs.first(where: { $0.snapshot?.tab(parts[1]) != nil }) else { continue }
        let tab = ProjectsFeature.OpenTab(mac: mac.id, tab: parts[1])
        switch parts[0] {
        case "close": store.send(.projects(.tabs(.closeTapped(tab))))
        case "start":
          store.send(.projects(.tabOpened(tab)))
          store.send(.projects(.tabs(.startTapped(tab))))
        default: break
        }
        return
      }
    }
  }
#endif
