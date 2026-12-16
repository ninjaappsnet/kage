#if DEBUG
  import ComposableArchitecture

  extension AppFeature {
    @MainActor
    public static func openTab(_ tab: MacSnapshot.Tab.ID, in store: StoreOf<AppFeature>) async {
      for await macs in store.publisher.projects.macs.values {
        guard let mac = macs.first(where: { $0.snapshot?.tab(tab) != nil }) else { continue }
        store.send(.projects(.tabOpened(ProjectsFeature.OpenTab(mac: mac.id, tab: tab))))
        return
      }
    }
  }
#endif
