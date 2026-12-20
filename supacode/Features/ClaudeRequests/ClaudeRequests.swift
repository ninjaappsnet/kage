import Combine
import Foundation
import Sharing

/// The questions of Claude that wait for an answer from a device, in memory only. A request is here exactly as long
/// as its hook waits.
@MainActor
final class ClaudeRequests {
  static let shared = ClaudeRequests.followingTheSwitch()
  private static let rememberedTaps = 500

  private struct Open {
    var request: ClaudeRequest
    var content: ClaudeQuestions
    var tab: UUID
    var hook: ClaudeHookConnection
  }

  private struct Answered {
    var request: UUID
    var tap: UUID
  }

  private let isOn: () -> Bool
  private var open: [Open] = []
  private var answered: [Answered] = []
  private var switchedOff: AnyCancellable?

  init(isOn: @escaping () -> Bool) {
    self.isOn = isOn
  }

  nonisolated deinit {}

  static func followingTheSwitch() -> ClaudeRequests {
    let requests = ClaudeRequests(isOn: {
      @Shared(.answersClaudeFromDevices) var isOn
      return isOn
    })
    @Shared(.answersClaudeFromDevices) var isOn
    requests.switchedOff = $isOn.publisher.filter { !$0 }.receive(on: DispatchQueue.main).sink { [weak requests] _ in
      MainActor.assumeIsolated { requests?.closeAll() }
    }
    return requests
  }

  var mayAnswer: Bool { isOn() }

  /// Keeps a hook's question until it is answered or its hook is gone. False when it isn't kept.
  func ask(id: UUID, tab: UUID, input: Data, from hook: ClaudeHookConnection) -> Bool {
    letGoOfWhatIsOver()
    guard isOn(), let content = ClaudeQuestions(input: input), !open.contains(where: { $0.request.id == id }),
      !answered.contains(where: { $0.request == id })
    else { return false }
    open.append(
      Open(request: ClaudeRequest(id: id, questions: content.questions), content: content, tab: tab, hook: hook))
    return true
  }

  func list(tab: UUID) -> [ClaudeRequest] {
    letGoOfWhatIsOver()
    return open.filter { $0.tab == tab }.map(\.request)
  }

  func answer(_ answer: ClaudeRequestAnswer, tab: UUID) -> ClaudeAnswerReply {
    letGoOfWhatIsOver()
    if let earlier = answered.first(where: { $0.request == answer.request }) {
      return earlier.tap == answer.tap ? .sent : .other
    }
    guard let index = open.firstIndex(where: { $0.request.id == answer.request && $0.tab == tab }) else {
      return .closed
    }
    guard open[index].content.answered(with: answer.choices) != nil else { return .refused }
    let hook = open.remove(at: index).hook
    answered.append(Answered(request: answer.request, tap: answer.tap))
    answered.removeFirst(max(0, answered.count - Self.rememberedTaps))
    hook.answer(answer)
    return .sent
  }

  func closeAll() {
    let closed = open
    open = []
    closed.forEach { $0.hook.close() }
  }

  private func letGoOfWhatIsOver() {
    guard isOn() else { return closeAll() }
    let gone = open.filter { !$0.hook.isThere() }
    open.removeAll { request in gone.contains { $0.request.id == request.request.id } }
    gone.forEach { $0.hook.close() }
  }
}
