import Testing

@testable import KageMobileKit

struct HostDialExplorerTests {
  @Test(.timeLimit(.minutes(3)))
  func everyOrderOfEventsAtUpToThreeAddressesKeepsTheDialsPromises() throws {
    var states = 0
    var lateSignatures = 0
    var lateConnections = 0
    var outcomes: Set<HostDial.Outcome> = []
    for kinds in DialWorld.Kind.combinations(upTo: 3) {
      let explored = DialExplorer.explore(DialWorld(kinds))
      states += explored.states
      lateSignatures += explored.lateSignatures
      lateConnections += explored.lateConnections
      outcomes.formUnion(explored.outcomes)
      if let problem = explored.problem { throw problem }
      #expect(DialWorld(kinds).after(explored.lastEvents) == explored.lastWorld, "the events don't lead back")
      for address in kinds.indices where kinds[address] == .mac {
        #expect(explored.outcomes.contains(.connected(address)), "the Mac at \(address) of \(kinds) is never reached")
      }
    }
    #expect(states >= 380_000)
    #expect(lateSignatures > 0)
    #expect(lateConnections > 0)
    #expect(
      outcomes == [
        .connected(0), .connected(1), .connected(2), .cancelled, .failed(.notAccepted), .failed(.hostIdentityChanged),
        .failed(.timedOut), .failed(.unreachable), .failed(.closed), .failed(.keyUnusable),
      ])
  }
}

struct DialWorld: Hashable {
  enum Kind: CaseIterable, Hashable {
    case mac
    case other
    case poser
    case silent
    case refused

    static func combinations(upTo count: Int) -> [[Kind]] {
      var lists: [[Kind]] = [[]]
      return (1...count).flatMap { _ in
        lists = lists.flatMap { list in allCases.map { list + [$0] } }
        return lists
      }
    }
  }

  enum Link: Hashable {
    case dialing
    case open
    case pinned
    case signing
    case signed
    case loggingIn
    case loggedIn
    case failing
    case closed
  }

  let kinds: [Kind]
  var dial: HostDial
  var links: [Link]
  var told: [Bool]
  var claimed: [Int] = []
  var offered: [Int] = []
  var outcomes: [HostDial.Outcome] = []
  var sawOtherKey = false
  var fired: Set<HostDial.Event> = []

  init(_ kinds: [Kind]) {
    self.kinds = kinds
    dial = HostDial(addressCount: kinds.count)
    links = Array(repeating: .dialing, count: kinds.count)
    told = Array(repeating: false, count: kinds.count)
  }

  var events: [HostDial.Event] {
    var events: [HostDial.Event] = [.findDeadline, .cancelled]
    if !claimed.isEmpty { events.append(.loginDeadline) }
    events.removeAll(where: fired.contains)
    return events + kinds.indices.flatMap(events(at:))
  }

  private func events(at address: Int) -> [HostDial.Event] {
    let kind = kinds[address]
    let own: [HostDial.Event] =
      switch links[address] {
      case .closed: []
      case .dialing: kind == .refused ? [] : [.sends(address), .connected(address)]
      case .open:
        switch kind {
        case .mac: [.pinnedKey(address)]
        case .poser: [.pinnedKey(address), .otherKey(address), .asksForLogin(address)]
        case .other: [.otherKey(address), .asksForLogin(address)]
        case .silent: [.asksForLogin(address)]
        case .refused: []
        }
      case .pinned: [kind == .mac ? .asksForLogin(address) : .otherKey(address)]
      case .signing, .signed: []
      case .loggingIn: [.accepted(address), .refusedLogin(address)]
      case .loggedIn, .failing: []
      }
    switch links[address] {
    case .closed: return []
    case .dialing: return own + [.closed(address)]
    case .open, .pinned, .signing, .signed, .loggingIn, .loggedIn, .failing:
      return own + [.sends(address), .fails(address), .closed(address)]
    }
  }

  func after(_ event: HostDial.Event) -> (world: DialWorld, effects: [HostDial.Effect]) {
    var next = self
    switch event {
    case .connected(let address): next.links[address] = .open
    case .pinnedKey(let address): next.links[address] = .pinned
    case .asksForLogin(let address): next.links[address] = .failing
    case .sends(let address): if links[address] == .signing { next.links[address] = .signed }
    case .accepted(let address): next.links[address] = .loggedIn
    case .refusedLogin(let address): next.links[address] = .failing
    case .closed(let address): next.links[address] = .closed
    case .fails(let address): if links[address] == .signing { next.links[address] = .failing }
    case .otherKey(let address):
      next.links[address] = .failing
      next.sawOtherKey = sawOtherKey || outcomes.isEmpty
    case .findDeadline, .loginDeadline, .cancelled: next.fired.insert(event)
    }
    let effects = next.dial.handle(event)
    for effect in effects { next.apply(effect) }
    return (next, effects)
  }

  private mutating func apply(_ effect: HostDial.Effect) {
    switch effect {
    case .close(let address): told[address] = true
    case .offer(let address):
      links[address] = .signing
      claimed.append(address)
    case .send(let address):
      guard links[address] == .signed else { return }
      links[address] = .loggingIn
      offered.append(address)
    case .finish(let outcome): outcomes.append(outcome)
    }
  }

  func after(_ events: [HostDial.Event]) -> DialWorld {
    events.reduce(self) { world, event in world.after(event).world }
  }

  func brokenPromise(since before: DialWorld, _ event: HostDial.Event, _ effects: [HostDial.Effect]) -> String? {
    if claimed.count > 1 || offered.count > 1 { return "OneOffer" }
    if claimed.contains(where: { kinds[$0] != .mac }) { return "OnlyTheMacIsClaimed" }
    if offered.contains(where: { kinds[$0] != .mac }) { return "NothingToStrangers" }
    if outcomes.count > 1 { return "ResultStands: a second result" }
    if !before.outcomes.isEmpty, offered != before.offered { return "ResultStands: the key is sent after the result" }
    if effects.contains(.finish(.failed(.keyUnusable))) != before.cannotSign(event) {
      return "KeyBlamed: the key is blamed for something else, or its failure isn't said"
    }
    return before.brokenAnswer(to: event, effects) ?? brokenOutcome ?? brokenClosing
  }

  func signsTooLate(_ event: HostDial.Event) -> Bool {
    kinds.indices.contains { event == .sends($0) && links[$0] == .signing && !outcomes.isEmpty }
  }

  private func cannotSign(_ event: HostDial.Event) -> Bool {
    kinds.indices.contains { event == .fails($0) && links[$0] == .signing && outcomes.isEmpty }
  }

  func connectsTooLate(_ event: HostDial.Event) -> Bool {
    kinds.indices.contains { event == .connected($0) && told[$0] }
  }

  private func brokenAnswer(to event: HostDial.Event, _ effects: [HostDial.Effect]) -> String? {
    switch event {
    case .asksForLogin(let address), .refusedLogin(let address):
      effects.contains(.offer(address)) == effects.contains(.close(address)) ? "a login question isn't answered" : nil
    case .connected(let address):
      told[address] && !effects.contains(.close(address)) ? "LosersClose: a late connection stays open" : nil
    case .sends(let address):
      effects == [needs(address) ? .send(address) : .close(address)]
        ? nil : "a connection sends after its part is over, or can't while it is needed"
    default: nil
    }
  }

  private func needs(_ address: Int) -> Bool {
    guard links[address] != .failing else { return false }
    return switch outcomes.first {
    case nil: claimed.isEmpty || claimed == [address]
    case .connected(let kept): kept == address
    case .failed, .cancelled: false
    }
  }

  private var brokenOutcome: String? {
    switch outcomes.first {
    case nil:
      let isOver = fired.contains(claimed.isEmpty ? .findDeadline : .loginDeadline)
      return isOver ? "Ends: every limit passed without a result" : nil
    case .connected(let address): return offered == [address] ? nil : "ConnectedToTheClaimed"
    case .failed(.hostIdentityChanged):
      return claimed.isEmpty && sawOtherKey && (fired.contains(.findDeadline) || isSettled) ? nil : "NotMasked"
    case .failed(.timedOut):
      guard claimed.isEmpty else {
        return fired.contains(.loginDeadline) ? nil : "a login is cut short by another limit"
      }
      return sawOtherKey || !fired.contains(.findDeadline) ? "SaysSo" : nil
    case .failed(.unreachable):
      return !claimed.isEmpty || sawOtherKey || !isSettled ? "SaysSo" : nil
    case .failed(.notAccepted): return offered.isEmpty ? "a key that was never sent is refused" : nil
    case .failed: return claimed.isEmpty ? "a login that never began is reported" : nil
    case .cancelled: return nil
    }
  }

  private var isSettled: Bool { links.allSatisfy { $0 == .closed || $0 == .failing } }

  private var kept: Int? {
    switch outcomes.first {
    case nil: claimed.first
    case .connected(let address): address
    case .failed, .cancelled: nil
    }
  }

  private var brokenClosing: String? {
    guard !claimed.isEmpty || !outcomes.isEmpty else { return nil }
    if let kept, told[kept] { return "OnlyTheMacIsClaimed: the claimed connection was closed" }
    let left = kinds.indices.contains { $0 != kept && links[$0] != .closed && !told[$0] }
    return left ? "LosersClose: a connection that lost was left open" : nil
  }
}

enum DialExplorer {
  struct Problem: Error, CustomStringConvertible {
    var promise: String
    var kinds: [DialWorld.Kind]
    var events: [HostDial.Event]

    var description: String { "\(promise) broke at \(kinds) after \(events)" }
  }

  struct Exploration {
    var states = 0
    var lateSignatures = 0
    var lateConnections = 0
    var outcomes: Set<HostDial.Outcome> = []
    var lastEvents: [HostDial.Event] = []
    var lastWorld: DialWorld
    var problem: Problem?
  }

  private struct Step {
    var world: DialWorld
    var parent: Int
    var event: HostDial.Event?
  }

  static func explore(_ start: DialWorld) -> Exploration {
    var reached: Set<DialWorld> = [start]
    var steps = [Step(world: start, parent: 0, event: nil)]
    var exploration = Exploration(lastWorld: start)
    var index = 0
    while index < steps.count {
      let world = steps[index].world
      for event in world.events {
        let (next, effects) = world.after(event)
        if let promise = next.brokenPromise(since: world, event, effects) {
          exploration.states = steps.count
          exploration.problem = Problem(
            promise: promise, kinds: start.kinds, events: events(to: index, in: steps) + [event])
          return exploration
        }
        if world.signsTooLate(event) { exploration.lateSignatures += 1 }
        if world.connectsTooLate(event) { exploration.lateConnections += 1 }
        guard reached.insert(next).inserted else { continue }
        steps.append(Step(world: next, parent: index, event: event))
        exploration.outcomes.formUnion(next.outcomes)
      }
      index += 1
    }
    exploration.states = steps.count
    exploration.lastEvents = events(to: steps.count - 1, in: steps)
    exploration.lastWorld = steps[steps.count - 1].world
    return exploration
  }

  private static func events(to last: Int, in steps: [Step]) -> [HostDial.Event] {
    var events: [HostDial.Event] = []
    var index = last
    while let event = steps[index].event {
      events.append(event)
      index = steps[index].parent
    }
    return events.reversed()
  }
}
