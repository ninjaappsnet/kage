import ComposableArchitecture
import Foundation

/// The alerts of the projects list: one is on screen and the others wait here. A question is asked with `ask`, a
/// failure told with `report`, a question the app no longer wants withdrawn with `takeBackQuestions`. The next alert is
/// handed over only after the one before has been gone for `AlertQueue.gap`, because SwiftUI shows an alert when
/// its binding turns from nil to a value and loses one set while the one before is still going away. That holds for
/// an alert that arrives later too, so the gap follows every alert that goes away, waiting ones or not. The unread list
/// and a pull request show the alerts themselves while they cover the projects, so a longer gap follows their coming
/// and going, and an alert on screen then is shown again by the one that took over.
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
  /// A sheet takes longer to come or go than an alert: about 0.6 s in the Simulator on a busy Mac.
  static let screenGap = Duration.seconds(1)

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

  /// A question with such a button is on screen or waits for it.
  func isAsking(where isWanted: (ProjectsFeature.Action.Alert) -> Bool) -> Bool {
    alertQueue.waiting.contains { $0.alert.isConfirming(where: isWanted) }
      || alert?.isConfirming(where: isWanted) ?? false
  }

  fileprivate mutating func showAlertAgain() {
    guard let shown = alert else { return }
    let kind = shown.isConfirming { _ in true } ? AlertQueue.Kind.question : .failure
    alertQueue.waiting.insert(AlertQueue.Entry(alert: shown, kind: kind), at: 0)
    alert = nil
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

private enum AlertClockKey: DependencyKey {
  static let liveValue: (any Clock<Duration>)? = nil
  static let testValue: (any Clock<Duration>)? = nil
}

extension DependencyValues {
  /// The clock of the pauses between alerts: `continuousClock` unless a test sets another one.
  var alertClock: any Clock<Duration> {
    get { self[AlertClockKey.self] ?? continuousClock }
    set { self[AlertClockKey.self] = newValue }
  }
}

struct QueuedAlerts<Base: Reducer>: Reducer
where Base.State == ProjectsFeature.State, Base.Action == ProjectsFeature.Action {
  @Dependency(\.alertClock) var clock
  let base: Base

  private enum CancelID { case settling }

  func reduce(into state: inout Base.State, action: Base.Action) -> Effect<Base.Action> {
    let (wasShowing, hadNewsOnTop) = (state.alert != nil, state.hasNewsOnTop)
    if case .alertQueue(.settled) = action { state.alertQueue.isSettling = false }
    let effect = base.reduce(into: &state, action: action)
    let isShownElsewhere = state.hasNewsOnTop != hadNewsOnTop
    if isShownElsewhere { state.showAlertAgain() }
    if isShownElsewhere || (wasShowing && state.alert == nil) {
      state.alertQueue.isSettling = true
      let gap = isShownElsewhere ? AlertQueue.screenGap : AlertQueue.gap
      return .merge(effect, Self.settle(for: gap, on: clock))
    }
    if state.alert == nil, !state.alertQueue.isSettling, !state.alertQueue.waiting.isEmpty {
      state.alert = state.alertQueue.waiting.removeFirst().alert
    }
    return effect
  }

  private static func settle(for gap: Duration, on clock: any Clock<Duration>) -> Effect<Base.Action> {
    .run { send in
      try await clock.sleep(for: gap)
      await send(.alertQueue(.settled))
    }
    .cancellable(id: CancelID.settling, cancelInFlight: true)
  }
}
