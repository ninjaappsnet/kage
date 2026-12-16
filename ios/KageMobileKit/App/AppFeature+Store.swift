import ComposableArchitecture

extension AppFeature {
  @MainActor
  public static func store(
    deviceName: String, withDependencies prepare: @escaping (inout DependencyValues) -> Void = { _ in }
  ) -> StoreOf<AppFeature> {
    Store(initialState: State(deviceName: deviceName), reducer: { AppFeature() }, withDependencies: prepare)
  }
}
