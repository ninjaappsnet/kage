import Foundation

/// The keys of one message, in order. Each write is chosen from what the screen shows of Claude's prompt right before
/// it. A screen can be older than keys that were typed for an earlier message, so only marks, which destroy nothing,
/// are typed until one shows; after that nothing is chosen that could run a draft, join it or lose it.
nonisolated struct DeviceSayKeys {
  nonisolated enum Choice: Equatable {
    case write(Data)
    case lookAgain(DeviceSayObstacle)
    case stop(DeviceSayObstacle)
  }

  nonisolated private enum Stage {
    case nothing
    case marked(SayMarks)
    case tookBack(leaving: SayMarks.Sight, DeviceSayObstacle)
    case typed(pieces: Int)
    case returned
  }

  private static let mostMarksInARow = 4
  private static let mostClearings = 4
  private static let backspace: UInt8 = 0x7F
  /// Ctrl+S sets aside what stands in the prompt. In one with nothing but white space it brings back what was set
  /// aside, or does nothing.
  private static let settingAside = Data([0x13])
  /// Leaves shell mode when nothing but marks stands behind the !.
  private static let leavingShellMode = Data([0x15, backspace])
  private static let pressingReturn = Data([0x0D])

  private let pieces: [String]
  /// The mark that was typed last for any message in this session, also as the last letter of one.
  private(set) var lastMark: Unicode.Scalar?
  private var typed = TypedWords()
  private var stage = Stage.nothing
  private var clearings = 0

  init(_ text: DeviceSayText, after lastMark: Unicode.Scalar?) {
    pieces = text.pieces
    self.lastMark = lastMark
  }

  var hasBegun: Bool { if case .nothing = stage { false } else { true } }
  var isDone: Bool { if case .returned = stage { true } else { false } }

  func outcome(_ obstacle: DeviceSayObstacle) -> DeviceSayOutcome {
    switch stage {
    case .nothing: .notTyped(obstacle)
    case .marked: .keysOnly(obstacle)
    case .tookBack(_, let reason): .keysOnly(reason)
    case .typed, .returned: .standsInPrompt(obstacle)
    }
  }

  mutating func next(_ prompt: ClaudePrompt?) -> Choice {
    guard let prompt else { return .lookAgain(.promptUnreadable) }
    switch stage {
    case .nothing: return begin(prompt)
    case .marked(let marks): return goOn(prompt, after: marks)
    case .tookBack(let before, let reason):
      guard before.isShown(by: prompt) else { return .lookAgain(reason) }
      stage = .nothing
      return .stop(reason)
    case .typed(let count):
      let isLast = count == pieces.count
      guard prompt.holds(typed, toTheEnd: isLast) else { return .lookAgain(.promptDiffers) }
      guard isLast else { return type(count) }
      stage = .returned
      return .write(Self.pressingReturn)
    case .returned: return .stop(.promptDiffers)
    }
  }

  private mutating func begin(_ prompt: ClaudePrompt) -> Choice {
    let sight = SayMarks.Sight(prompt)
    guard !sight.isOnlyWhiteSpace else { return .lookAgain(.whiteSpace) }
    if !sight.isEmpty {
      switch prompt.setAside {
      case .nothing: break
      case .hidden: return .lookAgain(.promptUnreadable)
      case .draft: guard prompt.mode == .words, sight.isALoneMark else { return .lookAgain(.twoDrafts) }
      }
    }
    return addAMark(to: sight, after: [])
  }

  private mutating func goOn(_ prompt: ClaudePrompt, after marks: SayMarks) -> Choice {
    let sight = SayMarks.Sight(prompt)
    guard let (others, count) = marks.leave(sight) else {
      guard sight.letters.last == marks.typed.last else { return .lookAgain(.promptUnreadable) }
      guard marks.typed.count < Self.mostMarksInARow else { return .lookAgain(.promptDiffers) }
      return addAMark(to: sight, after: marks.typed)
    }
    if others.isEmpty {
      switch prompt.mode {
      case .words: return type(0, after: Self.backspaces(count))
      case .shell: return clear(with: Self.leavingShellMode, orLeave: others, count)
      case nil: return .lookAgain(.promptUnreadable)
      }
    }
    guard !others.isOnlyWhiteSpace else { return takeBack(count, to: others, .whiteSpace) }
    switch prompt.setAside {
    case .nothing: return clear(with: Self.backspaces(count) + Self.settingAside, orLeave: others, count)
    case .hidden: return .lookAgain(.promptUnreadable)
    case .draft:
      guard prompt.mode == .words, others.isALoneMark else { return takeBack(count, to: others, .twoDrafts) }
      return clear(with: Self.backspaces(count + 1), orLeave: others, count)
    }
  }

  private mutating func addAMark(to sight: SayMarks.Sight, after typed: [Unicode.Scalar]) -> Choice {
    let mark = nextMark(after: sight.letters.last)
    stage = .marked(SayMarks(typed: typed + [mark], before: sight))
    return .write(Data(String(mark).utf8))
  }

  /// The mark behind these keys shows when they have worked.
  private mutating func clear(with keys: Data, orLeave others: SayMarks.Sight, _ count: Int) -> Choice {
    guard clearings < Self.mostClearings else { return takeBack(count, to: others, .promptDiffers) }
    clearings += 1
    let mark = nextMark(after: nil)
    stage = .marked(SayMarks(typed: [mark], before: .empty))
    return .write(keys + Data(String(mark).utf8))
  }

  private mutating func takeBack(_ count: Int, to before: SayMarks.Sight, _ reason: DeviceSayObstacle) -> Choice {
    stage = .tookBack(leaving: before, reason)
    return .write(Self.backspaces(count))
  }

  private mutating func type(_ index: Int, after keys: Data = Data()) -> Choice {
    typed.append(pieces[index])
    stage = .typed(pieces: index + 1)
    if let last = typed.letters.last, SayMarks.all.contains(last) { lastMark = last }
    return .write(keys + DeviceSayText.pasted(pieces[index]))
  }

  private mutating func nextMark(after letter: Unicode.Scalar?) -> Unicode.Scalar {
    var mark = SayMarks.following(lastMark)
    if mark == letter { mark = SayMarks.following(mark) }
    lastMark = mark
    return mark
  }

  private static func backspaces(_ count: Int) -> Data { Data(repeating: backspace, count: count) }
}
