import Foundation

@testable import KageMobileKit

/// Made-up requests of Kage's hook.
enum AnswerSamples {
  static let colour = ClaudeQuestion(
    text: "Which colour?", header: "Colour",
    options: [.init(label: "Red", description: "Like a post box"), .init(label: "Blue", description: "Like the sea")],
    allowsSeveral: false)
  static let fruit = ClaudeQuestion(
    text: "Which fruit?", header: "Fruit",
    options: [
      .init(label: "Apple", description: "Sour"), .init(label: "Pear", description: "Sweet"),
      .init(label: "Plum", description: "Both"),
    ],
    allowsSeveral: true)

  static func request(_ number: Int, _ questions: ClaudeQuestion...) -> ClaudeRequest {
    let id = UUID(uuidString: String(format: "AAAAAAAA-0000-4000-8000-%012d", number))!
    return ClaudeRequest(id: id, questions: questions)
  }

  static func reply(_ reply: ClaudeAnswerReply) -> KageSSHOutput {
    KageSSHOutput(
      exitStatus: 0,
      output: (try? DeviceClaudeRequestsWire.line(DeviceClaudeRequestsWire.Reply(reply: reply))) ?? Data())
  }
}

/// The whole app with the chat of the first tab on Studio open, where Claude may ask.
@MainActor
struct ChatAnswerPhone {
  let chat: ChatSendPhone

  static func arrived(
    listsCommands: Bool? = true, listsChanges: Bool? = true, tellsReasons: Bool? = true,
    listsPlans: Bool? = nil, listsApprovals: Bool? = nil, ends: LateEnds? = nil
  ) async throws -> ChatAnswerPhone {
    var chat = try ChatSendPhone(ends: ends)
    chat.listsCommands = listsCommands
    chat.listsChanges = listsChanges
    chat.tellsReasons = tellsReasons
    chat.listsPlans = listsPlans
    chat.listsApprovals = listsApprovals
    await chat.arrive()
    return ChatAnswerPhone(chat: chat)
  }

  var phone: TypingPhone { chat.phone }
  var tab: ProjectsFeature.OpenTab { chat.tab }
  var studio: ScriptedMac { phone.view(phone.studio) }
  var typing: ScriptedTyping { phone.typing }
  var answers: ChatAnswerState { phone.state.projects.chatAnswer }
  var card: ChatAnswerState.Card? { answers.card(in: tab) }
  var says: ChatAnswerState.Says? { card.flatMap { answers.tap(on: $0.request.id)?.says } }
  var sent: [ClaudeRequestAnswer] { typing.answered.map(\.answer) }

  func list(_ requests: [ClaudeRequest], waiting: ClaudeWaiting? = nil) async {
    await phone.after { studio.list(ClaudeRequestList(requests: requests, waiting: waiting)) }
  }

  func send(_ action: ChatAnswerAction) async { await phone.send(.projects(.chatAnswer(action))) }

  /// The views that draw the card, one after the other.
  static let (view, laterView) = (UUID(), UUID())

  func show(by view: UUID = view) async {
    guard let id = card?.request.id else { return }
    await send(.cardShown(id, view: view))
  }

  func hide(by view: UUID = view) async {
    guard let id = card?.request.id else { return }
    await send(.cardHidden(id, view: view))
  }

  /// The card has been on the screen long enough to take a tap.
  func settle() async {
    await show()
    await phone.waitForConnections(ChatAnswerPresenter.settling)
  }

  func pick(_ label: String, in question: Int = 0) async { await send(.optionTapped(question: question, label: label)) }

  func tapSend() async {
    await send(.sendTapped)
    await chat.acceptTyping()
  }

  func reply(_ reply: ClaudeAnswerReply) async { await chat.answer(.success(AnswerSamples.reply(reply))) }

  func answer(_ result: Result<KageSSHOutput, any Error>) async { await chat.answer(result) }
}
