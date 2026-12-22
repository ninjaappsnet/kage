import Foundation

nonisolated struct DeviceSayTyping {
  /// Claude applies keys a moment after it read them, and its state file follows a prompt by some milliseconds.
  static let pause: Duration = .milliseconds(30)
  /// Claude may open a question this long after a hook or it itself reported one.
  static let quiet: Duration = .milliseconds(250)
  static let betweenScreens: Duration = .milliseconds(5)
  /// How long a prompt that can't be read, or shows two drafts, is looked at before the first key.
  static let patience: Duration = .seconds(2)

  var now: () -> ContinuousClock.Instant
  var catchUp: (ContinuousClock.Instant) -> DeviceSayObstacle?
  /// The screen as it is after everything the session printed until now, with its styles when asked for them.
  var screen: (_ isStyled: Bool, ContinuousClock.Instant) -> Result<String, DeviceSayObstacle>
  var listen: (Duration) -> Void
  var quietSince: () -> ContinuousClock.Instant
  var look: () -> DeviceSayObstacle?
  var write: (Data) -> Bool
  /// Before a write: the mark that was typed last once it is done. Nothing is written when it can't be kept.
  var remember: (Unicode.Scalar?) -> Bool
  var isTaken: () -> Bool
  var isWanted: () -> Bool

  func type(
    _ text: DeviceSayText, after lastMark: Unicode.Scalar?, by deadline: ContinuousClock.Instant
  ) -> DeviceSayOutcome? {
    var keys = DeviceSayKeys(text, after: lastMark)
    while true {
      if let obstacle = waitUntilTaken(by: deadline) { return keys.outcome(obstacle) }
      listen(Self.pause)
      switch typeNext(&keys, by: deadline) {
      case .written: if keys.isDone { return .typedAndReturned }
      case .unwanted: return nil
      case .stopped(let outcome): return outcome
      }
    }
  }

  nonisolated private enum Next {
    case written
    case unwanted
    case stopped(DeviceSayOutcome)
  }

  private func typeNext(_ keys: inout DeviceSayKeys, by deadline: ContinuousClock.Instant) -> Next {
    let isFirst = !keys.hasBegun
    var unread: (obstacle: DeviceSayObstacle, until: ContinuousClock.Instant)?
    var heldBack: DeviceSayObstacle?
    while true {
      let shown: String
      switch screen(isFirst, deadline) {
      case .success(let screen): shown = screen
      case .failure(.outOfTime): return .stopped(keys.outcome(heldBack ?? unread?.obstacle ?? .outOfTime))
      case .failure(let obstacle): return .stopped(keys.outcome(obstacle))
      }
      if isFirst, !isWanted() { return .unwanted }
      let rest = Self.quiet - (now() - quietSince())
      guard rest <= .zero else {
        if let obstacle = look() { return .stopped(keys.outcome(obstacle)) }
        guard now() + rest < deadline else { return .stopped(keys.outcome(.toolsKeepComing)) }
        heldBack = .toolsKeepComing
        listen(rest)
        continue
      }
      heldBack = nil
      guard now() < deadline else { return .stopped(keys.outcome(unread?.obstacle ?? .outOfTime)) }
      if let obstacle = look() { return .stopped(keys.outcome(obstacle)) }
      let before = keys
      switch keys.next(ClaudePrompt(screen: shown)) {
      case .write(let data):
        guard remember(keys.lastMark) else { return .stopped(before.outcome(.markUnknown)) }
        return write(data) ? .written : .stopped(keys.outcome(.notRunning))
      case .stop(let obstacle): return .stopped(keys.outcome(obstacle))
      case .lookAgain(let obstacle):
        let until = unread?.until ?? (isFirst ? min(deadline, now() + Self.patience) : deadline)
        unread = (obstacle, until)
        guard now() + Self.betweenScreens < until else { return .stopped(keys.outcome(obstacle)) }
        listen(Self.betweenScreens)
      }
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
