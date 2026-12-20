import Foundation

/// The keys of one message, in order. Each write is chosen from what the screen shows of Claude's prompt right before
/// it, and nothing is chosen that could run a draft, join it or lose it.
nonisolated struct DeviceSayKeys {
  nonisolated enum Choice: Equatable {
    case write(Data)
    case lookAgain(DeviceSayObstacle)
    case stop(DeviceSayObstacle)
  }

  nonisolated private enum Stage: Equatable {
    case nothing
    case marked(Character)
    case typed(pieces: Int)
    case returned
  }

  /// Ctrl+S sets aside what stands in the prompt. In one with nothing but white space it brings back what was set
  /// aside.
  private static let settingAside = Data([0x20, 0x13])
  private static let backspace = Data([0x7F])
  /// Leaves shell mode when nothing but a mark stands behind the !.
  private static let leavingShellMode = Data([0x15, 0x7F])
  private static let pressingReturn = Data([0x0D])
  private static let allMarks: [Character] = [".", ",", ";", ":"]

  private let pieces: [String]
  private var marks = Self.allMarks
  private var typed = TypedWords()
  private var stage = Stage.nothing

  init(_ text: DeviceSayText) { pieces = text.pieces }

  var hasBegun: Bool { stage != .nothing }
  var isDone: Bool { stage == .returned }

  func outcome(_ obstacle: DeviceSayObstacle) -> DeviceSayOutcome {
    switch stage {
    case .nothing: .notTyped(obstacle)
    case .marked: .keysOnly(obstacle)
    case .typed, .returned: .standsInPrompt(obstacle)
    }
  }

  mutating func next(_ prompt: ClaudePrompt?) -> Choice {
    guard let prompt else { return .lookAgain(.promptUnreadable) }
    switch stage {
    case .nothing: return begin(prompt)
    case .marked(let mark): return goOn(prompt, after: mark)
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
    let text = prompt.text
    marks.removeAll { $0 == text.last }
    guard !text.isEmpty else { return mark(after: Self.settingAside) }
    switch prompt.setAside {
    case .nothing: return mark(after: Self.settingAside)
    case .hidden: return .lookAgain(.promptUnreadable)
    case .draft:
      guard prompt.mode == .words, prompt.isWhole, Self.allMarks.map(String.init).contains(text) else {
        return .stop(.twoDrafts)
      }
      return mark(after: Self.backspace + Self.settingAside)
    }
  }

  /// The mark says that the screen is later than the keys before it.
  private mutating func goOn(_ prompt: ClaudePrompt, after mark: Character) -> Choice {
    let text = prompt.text
    guard text.last == mark else { return .lookAgain(.promptUnreadable) }
    if text.count == 1, prompt.isWhole {
      switch prompt.mode {
      case .words: return type(0)
      case .shell: return self.mark(after: Self.leavingShellMode)
      case nil: return .lookAgain(.promptUnreadable)
      }
    }
    if prompt.setAside == .draft { return .lookAgain(.twoDrafts) }
    return self.mark(after: Self.backspace + Self.settingAside.dropFirst())
  }

  private mutating func mark(after keys: Data) -> Choice {
    guard !marks.isEmpty else { return .stop(.promptDiffers) }
    let mark = marks.removeFirst()
    stage = .marked(mark)
    return .write(keys + Data(String(mark).utf8))
  }

  private mutating func type(_ index: Int) -> Choice {
    typed.append(pieces[index])
    stage = .typed(pieces: index + 1)
    return .write((index == 0 ? Self.backspace : Data()) + DeviceSayText.pasted(pieces[index]))
  }
}
