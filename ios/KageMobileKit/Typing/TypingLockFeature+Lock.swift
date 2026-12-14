import ComposableArchitecture
import Foundation

extension TypingLockFeature {
  static let idle = "Typing locked after 5 minutes without input."

  func take(_ surroundings: Surroundings, _ state: inout State) -> Effect<Action> {
    let before = state.surroundings
    state.surroundings = surroundings
    let typesInto = state.lock == .locked ? nil : before.shown?.mac
    let concerned = [typesInto, state.link?.mac, state.waiting?.mac].compactMap(\.self)
    let isStopped = concerned.contains { surroundings.macs[$0]?.endpoint != before.macs[$0]?.endpoint }
    let change =
      !surroundings.isOpen || isStopped ? lock(&state, because: nil) : settle(&state)
    if surroundings.shown != before.shown { state.problem = nil }
    return change
  }

  func unlock(_ state: inout State) -> Effect<Action> {
    guard let shown = state.surroundings.shown else { return .none }
    return ask(for: shown.mac, &state)
  }

  func run(_ action: TypingAction, _ state: inout State) -> Effect<Action> {
    let locking = lockIfOverdue(&state) ?? .none
    guard state.surroundings.isOpen, state.surroundings.macs[action.mac] != nil else {
      return .merge(locking, answer(action.id, .failure(TypingActionProblem.macUnavailable)))
    }
    let isBusy = state.waiting != nil || state.running.contains { $0.mac != action.mac }
    guard state.lock != .asking, !isBusy else {
      return .merge(locking, answer(action.id, .failure(TypingActionProblem.busy)))
    }
    state.waiting = action
    guard state.lock == .unlocked else { return .merge(locking, ask(for: action.mac, &state)) }
    return .merge(noteInput(&state), settle(&state))
  }

  func answer(_ action: TypingAction.ID, _ result: Result<KageSSHOutput, any Error>) -> Effect<Action> {
    .send(.delegate(.actionAnswered(action, result)))
  }

  private func ask(for mac: PairedMac.ID, _ state: inout State) -> Effect<Action> {
    guard state.lock == .locked, state.surroundings.isOpen, let name = state.surroundings.macs[mac]?.name else {
      return .none
    }
    state.lock = .asking
    state.attempt += 1
    state.problem = nil
    state.photoProblem = nil
    return .run { [biometrics, attempt = state.attempt] send in
      let answer = await biometrics.answer(to: "Type into sessions on \(name).")
      await send(.faceIDAnswered(FaceIDAnswer(attempt: attempt, result: answer)))
    }
    .cancellable(id: CancelID.prompt, cancelInFlight: true)
  }

  func take(_ answer: FaceIDAnswer, _ state: inout State) -> Effect<Action> {
    guard state.lock == .asking, answer.attempt == state.attempt else {
      try? answer.result.get().drop()
      return .none
    }
    switch answer.result {
    case .success(let pass):
      state.lock = .unlocked
      state.pass = pass
      return .merge(noteInput(&state), settle(&state))
    case .failure(let error):
      return lock(&state, because: BiometricsProblem(error).errorDescription)
    }
  }

  func noteInput(_ state: inout State) -> Effect<Action> {
    state.lastInput = date.now
    return .run { [clock] send in
      try await clock.sleep(for: Self.longestIdle)
      await send(.idleLimitReached)
    }
    .cancellable(id: CancelID.idle, cancelInFlight: true)
  }

  func lockIfOverdue(_ state: inout State) -> Effect<Action>? {
    guard let lastInput = state.lastInput,
      date.now.timeIntervalSince(lastInput) >= Self.longestIdle / .seconds(1)
    else { return nil }
    return idleTooLong(&state)
  }

  func idleTooLong(_ state: inout State) -> Effect<Action> {
    state.lock == .asking ? hangUp(&state) : lock(&state, because: Self.idle)
  }

  func lock(_ state: inout State, because problem: String?) -> Effect<Action> {
    .merge(lockInput(&state, because: problem), hangUp(&state))
  }

  /// Keeps the connection, which has to be closed when the last action running on it is answered.
  func lockInput(_ state: inout State, because problem: String?) -> Effect<Action> {
    guard state.lock != .locked else { return .none }
    state.lock = .locked
    state.problem = problem
    state.pass?.drop()
    state.pass = nil
    let dropped = [state.waiting].compactMap(\.self).map {
      answer($0.id, .failure(TypingActionProblem.notConfirmed))
    }
    state.waiting = nil
    let leaving = leaveAttach(&state, photosLost: "typing was locked first")
    return .merge([.cancel(id: CancelID.prompt), leaving] + dropped)
  }

  /// Closes the connection, whatever still runs on it.
  func hangUp(_ state: inout State) -> Effect<Action> {
    let cutOff = state.running.flatMap {
      [.cancel(id: CancelID.action($0.id)), answer($0.id, .failure(TypingActionProblem.interrupted))]
    }
    state.running = []
    state.lastInput = nil
    return .merge([.cancel(id: CancelID.idle), leaveLink(&state)] + cutOff)
  }
}
