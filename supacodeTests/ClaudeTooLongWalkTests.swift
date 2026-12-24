import Foundation
import Testing

@testable import supacode

/// Walks Kage's real ``ClaudeWaits``, asked and told the way a hook and the gate do it, through every order of what
/// Claude reports, two hooks, the switch, the tab and Kage quitting, beside a few lines that say what must come out.
@MainActor
struct ClaudeTooLongWalkTests {
  nonisolated enum Hook: String, CaseIterable, Hashable, Sendable {
    case write = "Write"
    case edit = "Edit"

    var words: String { self == .write ? "approve Write: a.txt" : "approve Update: a.txt" }
  }

  nonisolated enum Step: Hashable, Sendable, CaseIterable {
    case asksForPermission(String)
    case works
    case promptReturns
    case hookLearnsTheWait(Hook)
    case hookSaysTooLong(Hook)
    case switchGoesOff
    case tabLeaves
    case kageStartsAnew

    static let allCases: [Step] =
      (Hook.allCases.map(\.words) + ["approve Bash: ls"]).map(asksForPermission)
      + [.works, .promptReturns] + Hook.allCases.map(hookLearnsTheWait) + Hook.allCases.map(hookSaysTooLong)
      + [.switchGoesOff, .tabLeaves, .kageStartsAnew]
  }

  /// What must be so, said without a word of the code: a prompt is the present one, an earlier one or none.
  private struct Expected: Hashable {
    enum Learnt: Hashable { case nothing, present, earlier }

    var words: String?
    var learnt: [Hook: Learnt] = [.write: .nothing, .edit: .nothing]
    var isNoted = false
    var isOn = true
    var hasTheTab = true

    var says: Bool { isNoted && isOn && hasTheTab }

    private mutating func waits(for words: String?) {
      (self.words, isNoted) = (words, false)
      learnt = learnt.mapValues { $0 == .present ? .earlier : $0 }
    }

    mutating func take(_ step: Step) {
      switch step {
      case .asksForPermission(let words): waits(for: words)
      case .works, .promptReturns: waits(for: nil)
      case .hookLearnsTheWait(let hook): learnt[hook] = isOn && hasTheTab && words != nil ? .present : .nothing
      case .hookSaysTooLong(let hook):
        if learnt[hook] == .present, words == hook.words, isOn, hasTheTab { isNoted = true }
      case .switchGoesOff: isOn = false
      case .tabLeaves: hasTheTab = false
      case .kageStartsAnew: waits(for: nil)
      }
    }
  }

  private final class Kage {
    static let tab = ClaudeQuestionSamples.tab
    var isOn = true
    var hasTheTab = true
    var now = ContinuousClock.now
    var learnt: [Hook: String] = [:]
    lazy var waits = ClaudeWaits(now: { self.now })
    lazy var requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, allowsChanges: { self.isOn })

    nonisolated deinit {}

    func take(_ step: Step) {
      now += ClaudeWaits.headStartOfTheHook
      switch step {
      case .asksForPermission(let words): report(.blocked, words)
      case .works: report(.working, nil)
      case .promptReturns: waits.promptReturned(tab: Self.tab)
      case .hookLearnsTheWait(let hook):
        learnt[hook] = ClaudeRequestRuntime.owner(Self.tab, requests, waits, ownsTab: { _ in self.hasTheTab })?["wait"]
      case .hookSaysTooLong(let hook):
        guard let wait = learnt[hook] else { return }
        ClaudeRequestRuntime.noteTooLong(
          Self.tab, ["tool": hook.rawValue, "wait": wait], requests, waits, ownsTab: { _ in self.hasTheTab })
      case .switchGoesOff: isOn = false
      case .tabLeaves: hasTheTab = false
      case .kageStartsAnew: waits = ClaudeWaits(now: { self.now })
      }
    }

    private func report(_ state: ProgramStatusReport.State, _ words: String?) {
      let kind: ProgramStatusReport.Kind? = words == nil ? nil : .permission
      waits.report(ProgramStatusReport(state: state, kind: kind, app: "claude-code", message: words), tab: Self.tab)
    }

    func list(_ asks: [String: String]) -> ClaudeRequestList {
      now += ClaudeWaits.headStartOfTheHook
      return ClaudeRequestRuntime.list(Self.tab, asks, requests, waits, ownsTab: { _ in self.hasTheTab })
    }
  }

  private static let before = ["commands": "1", "changes": "1"]

  private static func problem(after path: [Step], _ expected: Expected) -> String? {
    let kage = Kage()
    path.forEach(kage.take)
    let waiting = expected.words.map { ClaudeWaiting(kind: .permission, words: $0) }
    let old = kage.list(before)
    guard old == ClaudeRequestList(waiting: waiting) else { return "an app from before got \(old)" }
    var told = waiting
    if expected.says { told?.reason = .changeTooLong }
    let new = kage.list(before.merging(["reasons": "1"]) { $1 })
    return new == ClaudeRequestList(waiting: told) ? nil : "it said \(new)"
  }

  @Test(.timeLimit(.minutes(5))) func everyOrderOfFiveSteps() async {
    var problems: [String] = []
    var (orders, words) = (0, 0)
    func walk(_ path: [Step], _ expected: Expected) async {
      if path.count < 4 { await Task.yield() }
      orders += 1
      if expected.says { words += 1 }
      if let problem = Self.problem(after: path, expected) { problems.append("\(path): \(problem)") }
      guard path.count < 5, problems.count < 3 else { return }
      for step in Step.allCases {
        var next = expected
        next.take(step)
        await walk(path + [step], next)
      }
    }
    await walk([], Expected())
    #expect(problems.isEmpty, "\(problems.first ?? "")")
    #expect(orders == (0...5).reduce(0) { $0 + Int(pow(Double(Step.allCases.count), Double($1))) })
    #expect(words > 0)
  }

  /// From every situation the walk can get into, one more step, however long the way there.
  @Test(.timeLimit(.minutes(5))) func everyStepFromEverySituation() async {
    var paths: [Expected: [Step]] = [Expected(): []]
    var waiting: [Expected] = [Expected()]
    var problems: [String] = []
    while let expected = waiting.popLast(), problems.count < 3 {
      await Task.yield()
      for step in Step.allCases {
        var next = expected
        next.take(step)
        let path = paths[expected, default: []] + [step]
        if let problem = Self.problem(after: path, next) { problems.append("\(path): \(problem)") }
        guard paths[next] == nil else { continue }
        paths[next] = path
        waiting.append(next)
      }
    }
    #expect(problems.isEmpty, "\(problems.first ?? "")")
    #expect(paths.keys.contains(where: \.says) && paths.count > 50)
  }
}
