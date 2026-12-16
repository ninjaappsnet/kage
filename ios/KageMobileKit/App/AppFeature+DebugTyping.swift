#if DEBUG
  import ComposableArchitecture

  extension AppFeature {
    /// Taps Unlock Typing once the open tab's screen is live.
    @MainActor
    public static func unlockTyping(in store: StoreOf<AppFeature>) async {
      for await isLive in store.publisher.projects.typing.surroundings.isLive.values where isLive {
        store.send(.projects(.typing(.unlockTapped)))
        return
      }
    }
  }
#endif
