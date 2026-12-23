import Foundation

/// Which lines of two texts are the same, with as few lines going and coming as possible.
nonisolated enum ClaudeLineDiff {
  nonisolated struct Match: Equatable, Sendable {
    var old: Int
    var new: Int
    var count: Int
  }

  private nonisolated struct Step {
    var parent: Int
    var match: Match
    var end: Int { match.old + match.count }
  }

  /// The greedy way of Myers. Where several answers are as short, it takes the one Claude Code's own diff takes.
  /// Nil when more than `most` lines go or come.
  static func matches<Line: Hashable>(_ old: [Line], _ new: [Line], most: Int) -> [Match]? {
    var numbers: [Line: Int] = [:]
    func numbered(_ lines: [Line]) -> [Int] {
      lines.map { line in
        let number = numbers[line] ?? numbers.count
        numbers[line] = number
        return number
      }
    }
    let (old, new) = (numbered(old), numbered(new))
    guard abs(old.count - new.count) <= most else { return nil }
    var steps: [Step] = []
    func reach(_ start: Int, _ diagonal: Int, from parent: Int) -> Int {
      var end = start
      while end < old.count, end - diagonal < new.count, old[end] == new[end - diagonal] { end += 1 }
      steps.append(Step(parent: parent, match: Match(old: start, new: start - diagonal, count: end - start)))
      return steps.count - 1
    }
    func isDone(_ step: Int, _ diagonal: Int) -> Bool {
      steps[step].end == old.count && steps[step].end - diagonal == new.count
    }
    var best = [0: reach(0, 0, from: -1)]
    if isDone(0, 0) { return path(to: 0, steps) }
    var changed = 0
    while changed < most {
      changed += 1
      var next: [Int: Int] = [:]
      for diagonal in stride(from: -changed, through: changed, by: 2) {
        let removing = best[diagonal - 1].flatMap { steps[$0].end < old.count ? $0 : nil }
        let adding = best[diagonal + 1].flatMap { steps[$0].end - diagonal <= new.count ? $0 : nil }
        let step: Int
        if let adding, removing.map({ steps[$0].end < steps[adding].end }) ?? true {
          step = reach(steps[adding].end, diagonal, from: adding)
        } else if let removing {
          step = reach(steps[removing].end + 1, diagonal, from: removing)
        } else {
          continue
        }
        if isDone(step, diagonal) { return path(to: step, steps) }
        next[diagonal] = step
      }
      best = next
    }
    return nil
  }

  private static func path(to last: Int, _ steps: [Step]) -> [Match] {
    var matches: [Match] = []
    var step = last
    while step >= 0 {
      if steps[step].match.count > 0 { matches.append(steps[step].match) }
      step = steps[step].parent
    }
    return matches.reversed()
  }
}
