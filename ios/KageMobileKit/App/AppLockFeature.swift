import ComposableArchitecture

/// Face ID or Touch ID before the app shows or does anything, modelled in formal/ios-typing-lock/TypingLock.tla.
@Reducer
public struct AppLockFeature {
  enum Phase: Equatable {
    case locked
    case asking
    case open(BiometricPass)
  }

  @ObservableState
  public struct State: Equatable {
    var phase = Phase.locked
    var attempt = 0
    var isOnScreen = false
    /// Once per arrival: coming back from Face ID's own prompt is no new arrival.
    var asksByItself = true
    var problem: String?

    var isOpen: Bool { pass != nil }

    var pass: BiometricPass? {
      guard case .open(let pass) = phase else { return nil }
      return pass
    }
  }

  public struct Answer: Sendable {
    var attempt: Int
    var result: Result<BiometricPass, any Error>
  }

  @CasePathable
  public enum Action: Sendable {
    case cameOnScreen
    case leftScreen
    case unlockTapped
    case answered(Answer)
  }

  private enum CancelID { case prompt }

  private static let reason = "Open Kage."

  @Dependency(\.biometrics) var biometrics

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .cameOnScreen:
        state.isOnScreen = true
        return state.asksByItself ? ask(&state) : .none

      case .unlockTapped:
        return ask(&state)

      case .leftScreen:
        state.pass?.drop()
        state.phase = .locked
        state.isOnScreen = false
        state.asksByItself = true
        state.problem = nil
        return .cancel(id: CancelID.prompt)

      case .answered(let answer):
        guard state.phase == .asking, answer.attempt == state.attempt else {
          try? answer.result.get().drop()
          return .none
        }
        switch answer.result {
        case .success(let pass):
          state.phase = .open(pass)
        case .failure(let error):
          state.phase = .locked
          state.problem = BiometricsProblem(error).errorDescription
        }
        return .none
      }
    }
  }

  private func ask(_ state: inout State) -> Effect<Action> {
    guard state.phase == .locked, state.isOnScreen else { return .none }
    state.phase = .asking
    state.attempt += 1
    state.asksByItself = false
    state.problem = nil
    return .run { [biometrics, attempt = state.attempt] send in
      await send(.answered(Answer(attempt: attempt, result: await biometrics.answer(to: Self.reason))))
    }
    .cancellable(id: CancelID.prompt, cancelInFlight: true)
  }
}
