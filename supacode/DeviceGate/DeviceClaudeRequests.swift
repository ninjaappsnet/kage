import Foundation

nonisolated struct DeviceClaudeRequests {
  static let headStart: Duration = .seconds(2)

  private var sent: ClaudeRequestList?
  private var waitsSince: ContinuousClock.Instant?

  mutating func next(
    _ list: ClaudeRequestList, stateSays waiting: ClaudeWaiting.Kind?, at now: ContinuousClock.Instant
  ) -> ClaudeRequestList? {
    var list = list
    if list.requests.isEmpty, list.waiting == nil, let waiting {
      let since = waitsSince ?? now
      waitsSince = since
      if now - since >= Self.headStart { list.waiting = ClaudeWaiting(kind: waiting) }
    } else {
      waitsSince = nil
    }
    guard list != sent else { return nil }
    sent = list
    return list
  }
}

nonisolated protocol WaitingClaude {
  var isRunning: Bool { get }
  var stateSays: ClaudeWaiting.Kind? { get }
}

nonisolated extension ClaudeProcess: WaitingClaude {
  var isRunning: Bool { identity.isRunning }
  var stateSays: ClaudeWaiting.Kind? { ClaudeState.of(identity.pid, in: folder)?.waiting }
}

nonisolated struct ClaudeStateWatch {
  static let searchEvery: Duration = .seconds(3)

  var find: () -> (any WaitingClaude)?
  private var claude: (any WaitingClaude)?
  private var searched: ContinuousClock.Instant?

  init(find: @escaping () -> (any WaitingClaude)?) { self.find = find }

  mutating func stateSays(at now: ContinuousClock.Instant) -> ClaudeWaiting.Kind? {
    if claude?.isRunning != true, searched.map({ now - $0 >= Self.searchEvery }) != false {
      claude = find()
      searched = now
    }
    return claude?.stateSays
  }
}
