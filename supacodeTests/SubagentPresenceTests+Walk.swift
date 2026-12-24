import Darwin
import Foundation
import Testing

@testable import supacode

/// Kage's real reducer in every order of `formal/ios-subagents/Subagents.tla`, up to a bound.
extension SubagentPresenceTests {
  @Test(.timeLimit(.minutes(5)), arguments: [true, false])
  func inEveryOrderANumberIsTheNumber(_ hasHook: Bool) async throws {
    var seen: Set<SubagentWorld.Key> = []
    var next = [SubagentWorld(hasHook: hasHook)]
    var numbers = 0
    while let world = next.popLast() {
      guard seen.insert(world.key).inserted else { continue }
      if seen.count.isMultiple(of: 50) { await Task.yield() }
      if let problem = world.problem {
        Issue.record("\(problem) after \(world.path.joined(separator: ", "))")
        return
      }
      if world.kage.list?.isEmpty == false { numbers += 1 }
      next += world.steps
    }
    #expect(seen.count > 10_000 && numbers > 1_000, "\(seen.count) states, \(numbers) with subagents")
  }
}

@MainActor
struct SubagentWorld {
  enum Said: Hashable {
    case report(ProgramStatusReport.State, String?, from: pid_t)
    case prompt(pid_t)
    case hook(pid_t)

    func isSaid(by session: pid_t) -> Bool {
      switch self {
      case .report(_, _, let from), .prompt(let from), .hook(let from): from == session
      }
    }

    func ends(_ session: pid_t) -> Bool {
      self == .prompt(session) || self == .report(.clear, nil, from: session)
    }
  }

  struct Claude: Hashable {
    var session: pid_t = 0
    var isAlive = false
    var main = ProgramStatusReport.State.idle
    var running: Set<String> = []
    var isPromptDue = false
  }

  struct Bounds: Hashable {
    var starts = 0
    var turns = 0
    var trouble = 0
  }

  struct Key: Hashable {
    let claude: Claude
    let left: Bounds
    let pipe: [Said]
    let late: [Said]
    let flags: [Bool]
    let source: String
    let pids: Set<pid_t>
    let list: [String?]?
    let origin: [String: pid_t]
    let ended: pid_t
  }

  static let ids = ["a", "b"]

  let hasHook: Bool
  private(set) var kage = SubagentKage()
  private(set) var path: [String] = []
  private var claude = Claude()
  private var used = Bounds()
  private var pipe: [Said] = []
  private var late: [Said] = []
  private var isOpen = true
  private var isGap = false
  /// A report got lost and Kage has no way to know it.
  private var isMissed = false
  /// Claude is gone, nothing told Kage, and no later one has been idle or done since.
  private var isSilent = false
  /// The session whose report last said that this one works, while it is listed.
  private var origin: [String: pid_t] = [:]
  /// The newest session Kage was told has ended.
  private var ended: pid_t = 0

  init(hasHook: Bool) { self.hasHook = hasHook }

  var key: Key {
    Key(
      claude: claude, left: used, pipe: pipe, late: late, flags: [isOpen, isGap, isMissed, isSilent],
      source: kage.record.map { "\($0.source) \($0.activity)" } ?? "", pids: kage.record?.pids ?? [],
      list: kage.list, origin: origin, ended: ended)
  }

  var problem: String? {
    guard let list = kage.list else { return nil }
    guard isOpen else { return "a closed tab has a list" }
    guard origin.values.allSatisfy({ $0 > ended }) else { return "\(list) are listed and session \(ended) has ended" }
    guard pipe.isEmpty, late.isEmpty, !isMissed, !isSilent, Set(list) != claude.running else { return nil }
    return "\(list) are listed and \(claude.running) run"
  }

  var steps: [SubagentWorld] {
    guard isOpen else { return [] }
    return claudesSteps + theWaysSteps + kagesSteps
  }

  private var claudesSteps: [SubagentWorld] {
    var steps: [SubagentWorld] = []
    if !claude.isAlive, claude.session < 2 {
      for state in [ProgramStatusReport.State.idle, .working] {
        steps += step("starts \(state)") { world in
          world.claude = Claude(session: world.claude.session + 1, isAlive: true, main: state)
          let hook = world.hasHook ? [Said.hook(world.claude.session)] : []
          return world.say(hook + [.report(state, nil, from: world.claude.session)])
        }
      }
    }
    if claude.isPromptDue {
      steps += step("prompt") { world in
        world.claude.isPromptDue = false
        if !world.isGap { world.isSilent = false }
        return world.say([.prompt(world.claude.session)])
      }
    }
    guard claude.isAlive else { return steps }
    steps += endings
    if claude.main != .working, used.turns < 1 {
      steps += step("turn starts") { world in
        world.used.turns += 1
        return world.saysOfItself(.working)
      }
    }
    if claude.main == .working { steps += endsOfATurn }
    return claude.main == .idle || claude.main == .done ? steps : steps + subagentsSteps
  }

  private var endsOfATurn: [SubagentWorld] {
    var steps: [SubagentWorld] = []
    if claude.running.isEmpty { steps += step("turn ends") { $0.saysOfItself(.done) } }
    if used.trouble < 1 {
      steps += step("turn fails") { world in
        world.used.trouble += 1
        return world.saysOfItself(.error)
      }
    }
    if !claude.running.isEmpty, pipe.isEmpty { steps += step("Esc") { $0.saysOfItself(.working) } }
    if let ended = claude.running.first, claude.running.count == 1, pipe.isEmpty, used.starts < 2 {
      steps += step("nested \(ended) ends") { $0.wakeTheOther(of: ended) }
    }
    return steps
  }

  private var subagentsSteps: [SubagentWorld] {
    var steps: [SubagentWorld] = []
    for id in Self.ids where !claude.running.contains(id) && used.starts < 2 {
      steps += step("\(id) starts") { world in
        world.claude.running.insert(id)
        world.used.starts += 1
        return world.say([.report(.working, id, from: world.claude.session)])
      }
    }
    for id in claude.running {
      steps += step("\(id) ends") { world in
        world.claude.running.remove(id)
        return world.say([.report(.clear, id, from: world.claude.session)])
      }
    }
    return steps
  }

  private var endings: [SubagentWorld] {
    step("exits") { world in
      world.end(isSilent: world.isGap)
      return world.say([.report(.clear, nil, from: world.claude.session)])
    }
      + step("is killed") { world in
        world.end(isSilent: true)
        return true
      }
  }

  private var theWaysSteps: [SubagentWorld] {
    if isGap {
      return step("connects") {
        $0.isGap = false
        return true
      }
    }
    guard used.trouble < 1 else { return [] }
    var steps = step("falls asleep") { world in
      world.pipe = []
      world.late = []
      return world.changeWay()
    }
    steps += step("is woken") { world in
      world.late = world.pipe
      world.pipe = []
      return world.changeWay()
    }
    steps += step("Kage restarts") { world in
      world.used.trouble += 1
      world.pipe = []
      world.late = []
      if !world.claude.isAlive { world.isSilent = true }
      world.kage.restart()
      return true
    }
    if pipe.count > 1, case .report(_, .some, let session) = pipe[0], pipe[1].ends(session) {
      steps += step("overtaken") { world in
        world.used.trouble += 1
        world.pipe.swapAt(0, 1)
        return true
      }
    }
    guard !pipe.isEmpty else { return steps }
    return steps
      + step("lost") { world in
        world.used.trouble += 1
        world.pipe.removeFirst()
        world.isMissed = true
        if !world.claude.isAlive { world.isSilent = true }
        return true
      }
  }

  private var kagesSteps: [SubagentWorld] {
    var steps: [SubagentWorld] = []
    if let said = pipe.first {
      steps += step("reads \(said)") { world in
        world.pipe.removeFirst()
        world.hear(said)
        return true
      }
    }
    if let said = late.first {
      steps += step("reads late \(said)") { world in
        world.late.removeFirst()
        world.hear(said, isLate: true)
        return true
      }
    }
    if !claude.isAlive, kage.record?.pids.isEmpty == false, pipe.isEmpty, late.isEmpty {
      steps += step("sees it gone") { world in
        world.kage.itsProcessesAreGone()
        world.isSilent = false
        return true
      }
    }
    if kage.record?.pids == [1, 2], !(pipe + late).contains(where: { $0.isSaid(by: 1) }) {
      for looked in ["after", "before"] {
        steps += step("sees 1 gone, looked \(looked) 2 started") { world in
          world.kage.sees(gone: 1, in: looked == "after" ? [1, 2] : [1])
          world.ended = max(world.ended, 1)
          if world.claude.isAlive { world.isSilent = false }
          return true
        }
      }
    }
    return steps
      + step("closes") { world in
        world.isOpen = false
        world.kage.send(.surfaceClosed(world.kage.surface))
        return true
      }
  }

  private func step(_ name: String, _ change: (inout SubagentWorld) -> Bool) -> [SubagentWorld] {
    var world = self
    guard change(&world) else { return [] }
    let listed = world.kage.list ?? []
    world.origin = world.origin.filter { listed.contains($0.key) }
    world.path.append(name)
    return [world]
  }

  private mutating func saysOfItself(_ state: ProgramStatusReport.State) -> Bool {
    claude.main = state
    return say([.report(state, nil, from: claude.session)])
  }

  private mutating func say(_ said: [Said]) -> Bool {
    guard !isGap else { return true }
    pipe += said
    return pipe.count <= 2
  }

  /// As measured: "done" comes before the "clear" of the nested one, and the one that started it is woken at once.
  private mutating func wakeTheOther(of id: String) -> Bool {
    let session = claude.session
    used.starts += 1
    claude.running = Set(Self.ids).subtracting([id])
    guard !isGap else { return true }
    pipe = [
      .report(.done, nil, from: session), .report(.clear, id, from: session), .report(.working, nil, from: session),
    ]
    pipe += claude.running.map { .report(.working, $0, from: session) }
    return true
  }

  private mutating func end(isSilent: Bool) {
    claude.isAlive = false
    claude.main = .idle
    claude.running = []
    claude.isPromptDue = true
    self.isSilent = isSilent
  }

  private mutating func changeWay() -> Bool {
    used.trouble += 1
    isGap = true
    if !claude.isAlive { isSilent = true }
    kage.send(.programStatusInterrupted(surfaceID: kage.surface))
    return true
  }

  private mutating func hear(_ said: Said, isLate: Bool = false) {
    switch said {
    case .report(let state, nil, let session):
      kage.hear(state == .clear ? .cleared : .claude(state), isLate: isLate)
      if state == .done || state == .idle {
        isMissed = false
        if claude.isAlive, session == claude.session { isSilent = false }
      }
    case .report(let state, let id?, let session):
      kage.hear(state == .clear ? .subagentCleared(id) : .subagent(id, id), isLate: isLate)
      if state == .working { origin[id] = session }
    case .prompt: kage.promptReturns()
    case .hook(let pid): kage.hook("session_start", pid: pid)
    }
    for session in [claude.session - 1, claude.session] where said.ends(session) { ended = session }
  }
}
