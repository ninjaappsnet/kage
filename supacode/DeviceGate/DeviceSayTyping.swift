import Foundation

nonisolated struct DeviceSayTyping {
  /// Claude applies keys a moment after it read them, and its state file follows a prompt by some milliseconds.
  static let pause: Duration = .milliseconds(30)
  /// Claude may open a question this long after a hook or it itself reported one.
  static let quiet: Duration = .milliseconds(250)

  var now: () -> ContinuousClock.Instant
  var catchUp: (ContinuousClock.Instant) -> DeviceSayObstacle?
  var listen: (Duration) -> Void
  var quietSince: () -> ContinuousClock.Instant
  var look: () -> DeviceSayObstacle?
  var write: (Data) -> Bool
  var isTaken: () -> Bool
  var isWanted: () -> Bool

  /// Nil when nobody wanted the message any more before it was begun.
  func type(_ text: DeviceSayText, by deadline: ContinuousClock.Instant) -> DeviceSayOutcome? {
    for (index, piece) in text.writes.enumerated() {
      switch typeNext(piece, isFirst: index == 0, by: deadline) {
      case .written: break
      case .unwanted: return nil
      case .stopped(let obstacle): return index == 0 ? .notTyped(obstacle) : .standsInPrompt(obstacle)
      }
      if let obstacle = waitUntilTaken(by: deadline) { return .standsInPrompt(obstacle) }
      listen(Self.pause)
    }
    if case .stopped(let obstacle) = typeNext(DeviceSayText.pressingReturn, isFirst: false, by: deadline) {
      return .standsInPrompt(obstacle)
    }
    return .typedAndReturned
  }

  nonisolated private enum Next {
    case written
    case unwanted
    case stopped(DeviceSayObstacle)
  }

  private func typeNext(_ keys: Data, isFirst: Bool, by deadline: ContinuousClock.Instant) -> Next {
    while true {
      if let obstacle = catchUp(deadline) { return .stopped(obstacle) }
      if isFirst, !isWanted() { return .unwanted }
      let rest = Self.quiet - (now() - quietSince())
      if rest <= .zero {
        guard now() < deadline else { return .stopped(.outOfTime) }
        if let obstacle = look() { return .stopped(obstacle) }
        return write(keys) ? .written : .stopped(.notRunning)
      }
      if let obstacle = look() { return .stopped(obstacle) }
      guard now() + rest < deadline else { return .stopped(.toolsKeepComing) }
      listen(rest)
    }
  }

  /// zmx passes a write on one turn after it was told to, so the second answer comes when the terminal has it.
  private func waitUntilTaken(by deadline: ContinuousClock.Instant) -> DeviceSayObstacle? {
    if let obstacle = catchUp(deadline) ?? catchUp(deadline) { return obstacle }
    while !isTaken() {
      listen(.milliseconds(1))
      if let obstacle = catchUp(deadline) { return obstacle }
    }
    return nil
  }
}
