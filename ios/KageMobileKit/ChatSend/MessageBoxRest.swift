import ComposableArchitecture
import Foundation

@CasePathable
public enum MessageBoxAction: Equatable, Sendable {
  /// The app put the keyboard away, not the person.
  case keyboardPutAway(ProjectsFeature.OpenTab)
  case rested
}

/// After the app put the keyboard away a finger that was typing comes down where the keys stood, so for as long as a
/// card needs to settle no button at the message box takes a tap.
struct MessageBoxRest: Reducer {
  typealias State = ProjectsFeature.State
  typealias Action = ProjectsFeature.Action

  private enum CancelID { case rest }

  @Dependency(\.continuousClock) var clock

  func reduce(into state: inout State, action: Action) -> Effect<Action> {
    switch action {
    case .messageBox(.keyboardPutAway(let tab)):
      state.restingBox = tab
      return .run { [clock] send in
        try await clock.sleep(for: ChatAnswerPresenter.settling)
        await send(.messageBox(.rested))
      }
      .cancellable(id: CancelID.rest, cancelInFlight: true)

    case .messageBox(.rested):
      state.restingBox = nil
      return .none

    default:
      return .none
    }
  }
}
