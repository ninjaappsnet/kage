#if DEBUG
  import ComposableArchitecture

  /// Makes a store for a view hosted in a test. The test bundle links its own copy
  /// of ComposableArchitecture, and observing a store of that copy's type from a
  /// view of the app traps ("invalid unsafeDowncast").
  enum HostableStore {
    static func make<Feature: Reducer>(
      _ initialState: Feature.State,
      _ feature: Feature,
      withDependencies prepare: @escaping (inout DependencyValues) -> Void
    ) -> StoreOf<Feature> {
      Store(initialState: initialState, reducer: { feature }, withDependencies: prepare)
    }
  }
#endif
