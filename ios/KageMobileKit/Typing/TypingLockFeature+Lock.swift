import ComposableArchitecture
import Foundation

extension TypingLockFeature {
  static let idle = "The app wasn't used for 5 minutes."

  func take(_ surroundings: Surroundings, _ state: inout State) -> Effect<Action> {
    let before = state.surroundings
    state.surroundings = surroundings
    if surroundings.shown != before.shown { state.inputProblem = nil }
    guard let pass = surroundings.pass else { return lock(&state, because: nil) }
    if surroundings.shown != before.shown {
      state.problem = nil
      if let mac = surroundings.shown?.mac { state.resting[mac] = nil }
    }
    let stopped = Set(before.macs.keys).union(surroundings.macs.keys).filter {
      surroundings.macs[$0]?.endpoint != before.macs[$0]?.endpoint
    }
    let leaving = leave(stopped, asksFor: before.shown?.mac, &state)
    guard before.pass == nil else { return .merge(leaving, settle(&state)) }
    return .merge(leaving, unlock(with: .app(pass), &state))
  }

  /// Leaves Macs alone that may no longer be connected to. What typing does with the others goes on.
  private func leave(_ macs: Set<PairedMac.ID>, asksFor shown: PairedMac.ID?, _ state: inout State) -> Effect<Action> {
    let asksForOne = [shown, state.waiting?.mac].compactMap(\.self).contains(where: macs.contains)
    guard state.lock != .asking || !asksForOne else { return lock(&state, because: nil) }
    for mac in macs { state.resting[mac] = nil }
    var effects: [Effect<Action>] = []
    if let link = state.link, macs.contains(link.mac) {
      effects += [leaveAttach(&state, photosLost: Self.sessionLeft), cutOff(&state), leaveLink(&state)]
    }
    if let action = state.waiting, macs.contains(action.mac) {
      effects.append(answerWaiting(.macUnavailable, &state))
    }
    return .merge(effects)
  }

  private func unlock(with pass: Pass, _ state: inout State) -> Effect<Action> {
    state.lock = .unlocked
    state.pass = pass
    state.turn += 1
    state.problem = nil
    return .merge(noteUse(&state), settle(&state))
  }

  /// The user does something with the session on screen: typing tries its Mac again, or asks for the Face ID it needs.
  func use(_ state: inout State) -> Effect<Action> {
    guard let shown = state.surroundings.shown, state.surroundings.isOpen, !state.isCovered, state.lock != .asking
    else { return .none }
    let locking = lockIfOverdue(&state) ?? .none
    guard state.lock == .unlocked else { return .merge(locking, ask(for: shown.mac, &state)) }
    state.resting[shown.mac] = nil
    return .merge(noteUse(&state), settle(&state))
  }

  func run(_ action: TypingAction, _ state: inout State) -> Effect<Action> {
    let locking = lockIfOverdue(&state) ?? .none
    guard state.surroundings.isOpen, state.surroundings.macs[action.mac] != nil else {
      return .merge(locking, answer(action.id, .failure(TypingActionProblem.macUnavailable)))
    }
    if let turn = action.turn {
      guard state.lock == .unlocked, turn == state.turn else {
        return .merge(locking, answer(action.id, .failure(TypingActionProblem.notConfirmed)))
      }
      if let rest = state.resting[action.mac] {
        return answer(action.id, .failure(TypingActionProblem.notReached(rest.reason)))
      }
    }
    let isBusy = state.waiting != nil || state.running.contains { $0.mac != action.mac }
    guard state.lock != .asking, !isBusy else {
      return .merge(locking, answer(action.id, .failure(TypingActionProblem.busy)))
    }
    state.waiting = action
    guard action.turn == nil else { return settle(&state) }
    state.resting[action.mac] = nil
    guard state.lock == .unlocked else { return .merge(locking, ask(for: action.mac, &state)) }
    return .merge(noteUse(&state), settle(&state))
  }

  func answer(_ action: TypingAction.ID, _ result: Result<KageSSHOutput, any Error>) -> Effect<Action> {
    .send(.delegate(.actionAnswered(action, result)))
  }

  func answerWaiting(_ problem: TypingActionProblem, _ state: inout State) -> Effect<Action> {
    guard let action = state.waiting else { return .none }
    state.waiting = nil
    return answer(action.id, .failure(problem))
  }

  private func ask(for mac: PairedMac.ID, _ state: inout State) -> Effect<Action> {
    guard state.lock == .locked, state.surroundings.isOpen, let name = state.surroundings.macs[mac]?.name else {
      return .none
    }
    state.lock = .asking
    state.attempt += 1
    state.waiting?.hasAskedForFaceID = true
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
    case .success(let pass): return unlock(with: .own(pass), &state)
    case .failure(let error): return lock(&state, because: BiometricsProblem(error).errorDescription)
    }
  }

  /// The typing key can't sign with the Face ID typing has. An action the user waits for asks for another at once, but
  /// only once; without one, or with one sent without a tap, the next use asks.
  func signatureRefused(because reason: String, _ state: inout State) -> Effect<Action> {
    if let locking = lockIfOverdue(&state) { return locking }
    guard let action = state.waiting, action.turn == nil, !action.hasAskedForFaceID else {
      let isOwn = if case .own = state.pass { true } else { false }
      return lock(&state, because: isOwn ? reason : nil)
    }
    state.waiting = nil
    let locking = lock(&state, because: nil)
    state.waiting = action
    return .merge(locking, ask(for: action.mac, &state))
  }

  func noteUse(_ state: inout State) -> Effect<Action> {
    state.lastUse = date.now
    return .run { [clock] send in
      try await clock.sleep(for: Self.longestIdle)
      await send(.idleLimitReached)
    }
    .cancellable(id: CancelID.idle, cancelInFlight: true)
  }

  func noteTouch(_ state: inout State) -> Effect<Action> {
    guard state.lock == .unlocked else { return .none }
    return lockIfOverdue(&state) ?? noteUse(&state)
  }

  /// Comes first in every step while typing is unlocked: the timer may fire late.
  func lockIfOverdue(_ state: inout State) -> Effect<Action>? {
    isOverdue(state) ? lock(&state, because: Self.idle) : nil
  }

  func isOverdue(_ state: State) -> Bool {
    guard state.lock == .unlocked, let lastUse = state.lastUse else { return false }
    return date.now.timeIntervalSince(lastUse) >= Self.longestIdle / .seconds(1)
  }

  func lock(_ state: inout State, because problem: String?) -> Effect<Action> {
    guard state.lock != .locked else { return .none }
    let wasAsking = state.lock == .asking
    state.lock = .locked
    state.turn += 1
    state.problem = problem
    state.lastUse = nil
    state.resting = [:]
    if case .own(let pass) = state.pass { pass.drop() }
    state.pass = nil
    return .merge(
      wasAsking ? .cancel(id: CancelID.prompt) : .none, .cancel(id: CancelID.idle),
      leaveAttach(&state, photosLost: "typing was locked first"), answerWaiting(.notConfirmed, &state),
      cutOff(&state), leaveLink(&state))
  }

  /// Gives up what runs on the connection: nobody can tell any more whether the Mac does it.
  func cutOff(_ state: inout State) -> Effect<Action> {
    defer { state.sending = [] }
    for sending in state.sending { sending.permit.withdraw() }
    return .merge(
      state.running.flatMap {
        [.cancel(id: CancelID.action($0.id)), answer($0.id, .failure(TypingActionProblem.interrupted))]
      })
  }
}
