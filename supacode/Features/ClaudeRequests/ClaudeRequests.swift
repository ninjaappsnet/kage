import Combine
import Foundation
import Sharing

@MainActor
final class ClaudeRequests {
  static let shared = ClaudeRequests.followingTheSwitches()
  private static let rememberedTaps = 500

  private enum Content {
    case questions(ClaudeQuestions)
    case command

    var kind: ClaudeRequestKind {
      switch self {
      case .questions: .question
      case .command: .command
      }
    }

    func takes(_ answer: ClaudeRequestAnswer.Content) -> Bool {
      switch (self, answer) {
      case (.questions(let questions), .choices(let choices)): questions.answered(with: choices) != nil
      case (.command, .decision(let decision)): decision.isSayable
      default: false
      }
    }
  }

  private struct Open {
    var request: ClaudeRequest
    var content: Content
    var tab: UUID
    var hook: ClaudeHookConnection
  }

  private struct Answered {
    var request: UUID
    var tap: UUID
  }

  private let isOn: () -> Bool
  private let allowsCommands: () -> Bool
  private var open: [Open] = []
  private var answered: [Answered] = []
  private var switchedOff: AnyCancellable?

  init(isOn: @escaping () -> Bool, allowsCommands: @escaping () -> Bool = { false }) {
    self.isOn = isOn
    self.allowsCommands = allowsCommands
  }

  nonisolated deinit {}

  static func followingTheSwitches() -> ClaudeRequests {
    @Shared(.answersClaudeFromDevices) var isOn
    @Shared(.allowsClaudesCommandsFromDevices) var allowsCommands
    let (answers, allows) = ($isOn, $allowsCommands)
    let requests = ClaudeRequests(isOn: { answers.wrappedValue }, allowsCommands: { allows.wrappedValue })
    requests.switchedOff = $isOn.publisher.merge(with: $allowsCommands.publisher).filter { !$0 }
      .receive(on: DispatchQueue.main)
      .sink { [weak requests] _ in
        MainActor.assumeIsolated { requests?.closeWhatIsSwitchedOff() }
      }
    return requests
  }

  var mayAnswer: Bool { mayAnswer(.question) }

  var mayAnswerCommands: Bool { mayAnswer(.command) }

  func mayAnswer(_ kind: ClaudeRequestKind) -> Bool {
    switch kind {
    case .question: isOn()
    case .command: allowsCommands()
    }
  }

  func ask(id: UUID, tab: UUID, input: Data, from hook: ClaudeHookConnection) -> Bool {
    guard mayAnswer(.question), let content = ClaudeQuestions(input: input) else { return false }
    return keep(ClaudeRequest(id: id, questions: content.questions), .questions(content), tab, hook)
  }

  func ask(id: UUID, tab: UUID, command: ClaudeCommand, from hook: ClaudeHookConnection) -> Bool {
    guard mayAnswer(.command) else { return false }
    return keep(ClaudeRequest(id: id, command: command), .command, tab, hook)
  }

  private func keep(
    _ request: ClaudeRequest, _ content: Content, _ tab: UUID, _ hook: ClaudeHookConnection
  ) -> Bool {
    letGoOfWhatIsOver()
    guard !open.contains(where: { $0.request.id == request.id }),
      !answered.contains(where: { $0.request == request.id })
    else { return false }
    open.append(Open(request: request, content: content, tab: tab, hook: hook))
    return true
  }

  /// Commands only for an app that asked for them: one from before can't read a list that holds one.
  func list(tab: UUID, withCommands: Bool = false) -> [ClaudeRequest] {
    letGoOfWhatIsOver()
    return open.filter { $0.tab == tab && (withCommands || $0.content.kind != .command) }.map(\.request)
  }

  func answer(_ answer: ClaudeRequestAnswer, tab: UUID) -> ClaudeAnswerReply {
    letGoOfWhatIsOver()
    if let earlier = answered.first(where: { $0.request == answer.request }) {
      return earlier.tap == answer.tap ? .sent : .other
    }
    guard let index = open.firstIndex(where: { $0.request.id == answer.request && $0.tab == tab }) else {
      return .closed
    }
    guard open[index].content.takes(answer.content) else { return .refused }
    let hook = open.remove(at: index).hook
    answered.append(Answered(request: answer.request, tap: answer.tap))
    answered.removeFirst(max(0, answered.count - Self.rememberedTaps))
    hook.answer(answer)
    return .sent
  }

  func closeAll() { close { _ in true } }

  private func closeWhatIsSwitchedOff() { close { !mayAnswer($0.content.kind) } }

  private func letGoOfWhatIsOver() {
    closeWhatIsSwitchedOff()
    close { !$0.hook.isThere() }
  }

  private func close(_ isOver: (Open) -> Bool) {
    let closed = open.filter(isOver)
    open.removeAll { request in closed.contains { $0.request.id == request.request.id } }
    closed.forEach { $0.hook.close() }
  }
}
