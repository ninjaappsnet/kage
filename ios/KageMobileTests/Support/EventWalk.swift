/// An app a walk drives: it offers events, takes them, and says when one breaks a promise.
@MainActor
protocol WalkedPhone: AnyObject {
  associatedtype World: Hashable
  associatedtype Event: Hashable

  var world: World { get }
  var events: [Event] { get }
  func take(_ event: Event) async -> String?
  /// Sends what may arrive late in this world. None of it may change anything.
  func takeLate() async -> (actions: Int, problem: String?)
}

/// Takes every event in every world it can reach.
@MainActor
final class EventWalk<Phone: WalkedPhone> {
  struct Problem: Error, CustomStringConvertible {
    var promise: String
    var events: [Phone.Event]
    var walked: [Phone.Event]

    var description: String {
      "\(promise) after \(events.map { "\($0)" }); the walk ended \(walked.suffix(12).map { "\($0)" })"
    }
  }

  private struct Node {
    var untried: [Phone.Event]
    var edges: [(event: Phone.Event, world: Int)] = []
  }

  private(set) var steps = 0
  private(set) var lateActions = 0
  private(set) var worlds: [Phone.World] = []
  private let makePhone: () -> Phone
  private var nodes: [Node] = []
  private var index: [Phone.World: Int] = [:]
  private var phone: Phone
  private var current = 0
  private var walked: [Phone.Event] = []

  init(_ makePhone: @escaping () -> Phone) {
    self.makePhone = makePhone
    phone = makePhone()
  }

  nonisolated deinit {}

  func explore() async throws {
    try await arrive(by: nil)
    while true {
      if let event = nodes[current].untried.popLast() {
        try await take(event)
      } else if let path = path(from: current, to: { !self.nodes[$0].untried.isEmpty }) {
        try await walk(path)
      } else if let path = path(from: 0, to: { !self.nodes[$0].untried.isEmpty }) {
        phone = makePhone()
        current = 0
        walked = []
        try await walk(path)
      } else {
        print("WALKED \(worlds.count) worlds, \(steps) steps, \(lateActions) late")
        return
      }
    }
  }

  private func take(_ event: Phone.Event) async throws {
    steps += 1
    walked.append(event)
    if let promise = await phone.take(event) { throw problem(promise, event) }
    try await arrive(by: event)
  }

  private func arrive(by event: Phone.Event?) async throws {
    let world = phone.world
    let from = current
    if let known = index[world] {
      current = known
    } else {
      current = nodes.count
      index[world] = current
      nodes.append(Node(untried: phone.events))
      worlds.append(world)
      let late = await phone.takeLate()
      lateActions += late.actions
      if let promise = late.problem { throw problem(promise, event, at: from) }
    }
    if let event { nodes[from].edges.append((event, current)) }
  }

  private func walk(_ path: [(event: Phone.Event, world: Int)]) async throws {
    for (event, world) in path {
      steps += 1
      walked.append(event)
      if let promise = await phone.take(event) { throw problem(promise, event) }
      guard phone.world == worlds[world] else {
        throw problem("the same events lead to \(phone.world), not to \(worlds[world]),", event)
      }
      current = world
    }
  }

  private func problem(_ promise: String, _ event: Phone.Event?, at node: Int? = nil) -> Problem {
    let node = node ?? current
    let path = path(from: 0, to: { $0 == node }) ?? []
    return Problem(promise: promise, events: path.map(\.event) + [event].compactMap(\.self), walked: walked)
  }

  private func path(
    from start: Int, to isGoal: (Int) -> Bool
  ) -> [(event: Phone.Event, world: Int)]? {
    var cameFrom: [Int: (node: Int, event: Phone.Event)] = [:]
    var queue = [start]
    var head = 0
    while head < queue.count {
      let node = queue[head]
      head += 1
      if isGoal(node) {
        var path: [(event: Phone.Event, world: Int)] = []
        var last = node
        while last != start, let (previous, event) = cameFrom[last] {
          path.append((event, last))
          last = previous
        }
        return path.reversed()
      }
      for (event, world) in nodes[node].edges where world != start && cameFrom[world] == nil {
        cameFrom[world] = (node, event)
        queue.append(world)
      }
    }
    return nil
  }
}
