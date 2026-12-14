import ComposableArchitecture

/// Lets the view keys sign only with the Face ID that opened the app.
struct SigningWithAppPass<Base: Reducer>: Reducer where Base.State == AppFeature.State {
  struct AppIsLocked: Error {}

  let base: Base

  func reduce(into state: inout Base.State, action: Base.Action) -> Effect<Base.Action> {
    let pass = state.lock.pass
    let signing = base.transformDependency(\.deviceKeys) { deviceKeys in
      let unlocked = deviceKeys.unlocked
      deviceKeys.keys = {
        guard let pass else { throw AppIsLocked() }
        return try await unlocked(pass)
      }
    }
    return signing.reduce(into: &state, action: action)
  }
}

extension Reducer where State == AppFeature.State {
  func signingWithAppPass() -> SigningWithAppPass<Self> { SigningWithAppPass(base: self) }
}
