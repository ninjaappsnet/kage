import ComposableArchitecture
import Foundation

/// The alerts of the projects list: one is on screen and the others wait here. A question is asked with `ask`, a
/// failure told with `report`, a question the app no longer wants withdrawn with `takeBackQuestions`. The next alert is
/// handed over only after the one before has been gone for `AlertQueue.gap`, because SwiftUI shows an alert when
/// its binding turns from nil to a value and loses one set while the one before is still going away. That holds for
/// an alert that arrives later too, so the gap follows every alert that goes away, waiting ones or not.
/// This file is the only place that sets `ProjectsFeature.State.alert`.
struct AlertQueue: Equatable {
  enum Kind: Equatable {
    case question
    case failure
  }

  struct Entry: Equatable {
    var alert: AlertState<ProjectsFeature.Action.Alert>
    var kind: Kind
  }

  static let gap = Duration.milliseconds(500)

  fileprivate(set) var waiting: [Entry] = []
  fileprivate(set) var isSettling = false
}

public enum AlertQueueAction: Equatable, Sendable {
  case settled
}

extension ProjectsFeature.State {
  mutating func ask(_ question: AlertState<ProjectsFeature.Action.Alert>) {
    alertQueue.waiting.append(AlertQueue.Entry(alert: question, kind: .question))
  }

  mutating func report(_ failure: AlertState<ProjectsFeature.Action.Alert>) {
    alertQueue.waiting.append(AlertQueue.Entry(alert: failure, kind: .failure))
  }

  mutating func takeBackQuestions(where isTaken: (ProjectsFeature.Action.Alert) -> Bool) {
    alertQueue.waiting.removeAll { $0.kind == .question && $0.alert.isConfirming(where: isTaken) }
    if let shown = alert, shown.isConfirming(where: isTaken) { alert = nil }
  }
}

extension AlertState where Action == ProjectsFeature.Action.Alert {
  fileprivate func isConfirming(where isTaken: (Action) -> Bool) -> Bool {
    buttons.contains { $0.action.action.map(isTaken) ?? false }
  }
}

struct QueuedAlerts<Base: Reducer>: Reducer
where Base.State == ProjectsFeature.State, Base.Action == ProjectsFeature.Action {
  @Dependency(\.continuousClock) var clock
  let base: Base

  func reduce(into state: inout Base.State, action: Base.Action) -> Effect<Base.Action> {
    let wasShowing = state.alert != nil
    if case .alertQueue(.settled) = action { state.alertQueue.isSettling = false }
    let effect = base.reduce(into: &state, action: action)
    if wasShowing, state.alert == nil {
      state.alertQueue.isSettling = true
      return .merge(effect, Self.settle(after: clock))
    }
    if state.alert == nil, !state.alertQueue.isSettling, !state.alertQueue.waiting.isEmpty {
      state.alert = state.alertQueue.waiting.removeFirst().alert
    }
    return effect
  }

  private static func settle(after clock: any Clock<Duration>) -> Effect<Base.Action> {
    .run { send in
      try await clock.sleep(for: AlertQueue.gap)
      await send(.alertQueue(.settled))
    }
  }
}
