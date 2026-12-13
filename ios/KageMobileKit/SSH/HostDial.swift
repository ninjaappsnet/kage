struct HostDial: Hashable, Sendable {
  enum Outcome: Hashable, Sendable {
    case connected(Int)
    case failed(KageSSHError)
    case cancelled
  }

  enum Event: Hashable, Sendable {
    case connected(Int)
    case closed(Int)
    case pinnedKey(Int)
    case otherKey(Int)
    case asksForLogin(Int)
    case sends(Int)
    case accepted(Int)
    case refusedLogin(Int)
    case fails(Int)
    case findDeadline
    case loginDeadline
    case cancelled
  }

  enum Effect: Hashable, Sendable {
    case close(Int)
    case offer(Int)
    case send(Int)
    case finish(Outcome)
  }

  private enum Connection: Hashable {
    case dialing
    case open
    case pinned
    case signing
    case login
    case closed
  }

  private var connections: [Connection]
  private var claimed: Int?
  private var sawOtherKey = false
  private var outcome: Outcome?

  init(addressCount: Int) { connections = Array(repeating: .dialing, count: addressCount) }

  mutating func handle(_ event: Event) -> [Effect] {
    switch event {
    case .connected(let address): connected(address)
    case .closed(let address): closed(address)
    case .pinnedKey(let address): pinnedKey(address)
    case .otherKey(let address): otherKey(address)
    case .asksForLogin(let address): asksForLogin(address)
    case .sends(let address): sends(address)
    case .accepted(let address): isLoggingIn(address) ? finish(.connected(address)) : []
    case .refusedLogin(let address): isLoggingIn(address) ? finish(.failed(.notAccepted)) : [.close(address)]
    case .fails(let address): isSigning(address) ? finish(.failed(.keyUnusable)) : []
    case .findDeadline: isLooking ? finish(.failed(sawOtherKey ? .hostIdentityChanged : .timedOut)) : []
    case .loginDeadline: isRunning && claimed != nil ? finish(.failed(.timedOut)) : []
    case .cancelled: isRunning ? finish(.cancelled) : []
    }
  }

  private var isRunning: Bool { outcome == nil }
  private var isLooking: Bool { isRunning && claimed == nil }
  private var isSettled: Bool { connections.allSatisfy { $0 == .closed } }

  private func isSigning(_ address: Int) -> Bool { isRunning && connections[address] == .signing }

  private func isLoggingIn(_ address: Int) -> Bool { isRunning && claimed == address && connections[address] == .login }

  private mutating func connected(_ address: Int) -> [Effect] {
    guard connections[address] == .dialing else { return [] }
    connections[address] = .open
    return isLooking ? [] : [.close(address)]
  }

  private mutating func pinnedKey(_ address: Int) -> [Effect] {
    if connections[address] == .open { connections[address] = .pinned }
    return []
  }

  private mutating func asksForLogin(_ address: Int) -> [Effect] {
    guard isLooking, connections[address] == .pinned else { return [.close(address)] + closed(address) }
    connections[address] = .signing
    claimed = address
    return closeAll(except: address) + [.offer(address)]
  }

  private mutating func sends(_ address: Int) -> [Effect] {
    guard isNeeded(address) else { return [.close(address)] }
    if connections[address] == .signing { connections[address] = .login }
    return [.send(address)]
  }

  private func isNeeded(_ address: Int) -> Bool {
    guard connections[address] != .closed else { return false }
    return switch outcome {
    case nil: claimed == nil || claimed == address
    case .connected(let kept): kept == address
    case .failed, .cancelled: false
    }
  }

  private mutating func otherKey(_ address: Int) -> [Effect] {
    guard connections[address] == .open || connections[address] == .pinned else { return [] }
    connections[address] = .closed
    sawOtherKey = sawOtherKey || isRunning
    return [.close(address)] + (isLooking && isSettled ? finish(.failed(.hostIdentityChanged)) : [])
  }

  private mutating func closed(_ address: Int) -> [Effect] {
    guard connections[address] != .closed else { return [] }
    connections[address] = .closed
    if isRunning, claimed == address { return finish(.failed(.closed)) }
    return isLooking && isSettled ? finish(.failed(sawOtherKey ? .hostIdentityChanged : .unreachable)) : []
  }

  private mutating func finish(_ outcome: Outcome) -> [Effect] {
    self.outcome = outcome
    let closing = if case .connected(let kept) = outcome { closeAll(except: kept) } else { closeAll(except: nil) }
    return closing + [.finish(outcome)]
  }

  private func closeAll(except kept: Int?) -> [Effect] {
    connections.indices.filter { $0 != kept && connections[$0] != .closed }.map(Effect.close)
  }
}
