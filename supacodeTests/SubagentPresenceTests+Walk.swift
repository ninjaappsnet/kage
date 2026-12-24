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
      if seen.count.isMultiple(of: 200) { await Task.yield() }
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
    case prompt
    case hook(pid_t)
  }

  struct Claude: Hashable {
    var session: pid_t = 0
    var isAlive = false
    var isBusy = false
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

  init(hasHook: Bool) { self.hasHook = hasHook }

  var key: Key {
    Key(
      claude: claude, left: used, pipe: pipe, late: late, flags: [isOpen, isGap, isMissed, isSilent],
      source: kage.record.map { "\($0.source) \($0.activity)" } ?? "", pids: kage.record?.pids ?? [],
      list: kage.list)
  }

  var problem: String? {
    guard let list = kage.list else { return nil }
    guard isOpen else { return "a closed tab has a list" }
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
          world.claude = Claude(session: world.claude.session + 1, isAlive: true, isBusy: state == .working)
          let hook = world.hasHook ? [Said.hook(world.claude.session)] : []
          return world.say(hook + [.report(state, nil, from: world.claude.session)])
        }
      }
    }
    if claude.isPromptDue {
      steps += step("prompt") { world in
        world.claude.isPromptDue = false
        if !world.isGap { world.isSilent = false }
        return world.say([.prompt])
      }
    }
    guard claude.isAlive else { return steps }
    steps += endings
    guard claude.isBusy else {
      guard used.turns < 1 else { return steps }
      return steps
        + step("turn starts") { world in
          world.claude.isBusy = true
          world.used.turns += 1
          return world.say([.report(.working, nil, from: world.claude.session)])
        }
    }
    if claude.running.isEmpty {
      steps += step("turn ends") { world in
        world.claude.isBusy = false
        return world.say([.report(.done, nil, from: world.claude.session)])
      }
    }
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
        world.hear(said)
        world.kage.send(.programStatusInterrupted(surfaceID: world.kage.surface))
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
    world.path.append(name)
    return [world]
  }

  private mutating func say(_ said: [Said]) -> Bool {
    guard !isGap else { return true }
    pipe += said
    return pipe.count <= 3
  }

  private mutating func end(isSilent: Bool) {
    claude.isAlive = false
    claude.isBusy = false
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

  private mutating func hear(_ said: Said) {
    switch said {
    case .report(let state, nil, let session):
      kage.hear(state == .clear ? .cleared : .claude(state))
      guard state == .done || state == .idle else { return }
      isMissed = false
      if claude.isAlive, session == claude.session { isSilent = false }
    case .report(let state, let id?, _): kage.hear(state == .clear ? .subagentCleared(id) : .subagent(id, id))
    case .prompt: kage.promptReturns()
    case .hook(let pid): kage.hook("session_start", pid: pid)
    }
  }
}
