import Foundation
import Testing

@testable import KageMobileKit

/// The whole way of a message: the app, sshd, the real gate, a real zmx session, and a made-up Claude in its terminal.
@MainActor
@Suite(.serialized)
struct ChatSendFlowTests {
  private func phone(on claude: TalkingClaude, mayType: Bool = true) async throws -> LivePhone {
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired, typingKey: mayType ? nil : paired.keys.view)
    phone.open(claude.tab)
    let hasChat = await phone.becomes { phone.connection?.chat.rows != nil }
    try #require(hasChat, "no chat: \(String(describing: phone.chat))")
    return phone
  }

  private func finish(_ phone: LivePhone, _ claude: TalkingClaude) async throws {
    await phone.leave()
    try await claude.end()
  }

  @Test(.timeLimit(.minutes(2)))
  func messagesReachClaudeAsTheyWereWrittenAndComeBackAsLinesOfTheChat() async throws {
    let claude = try await TalkingClaude()
    let phone = try await phone(on: claude)
    let long = "caf\u{E9} 👩‍👩‍👧 " + String(repeating: "long ", count: 400)
    let texts = ["Make it friendlier", "one\ntwo\nthree\nfour", "!not a command", long]
    for (number, text) in texts.enumerated() {
      phone.say(text, in: claude.tab)
      #expect(phone.sent(in: claude.tab).map(\.phase) == [.sending] && phone.box(in: claude.tab).isEmpty)
      #expect(
        await phone.becomes { phone.chatTexts.count == number + 1 && phone.sent(in: claude.tab).isEmpty },
        "\(phone.chatTexts) \(phone.sent(in: claude.tab)) \(phone.notice(in: claude.tab)?.text ?? "")")
    }
    #expect(claude.messages.map(Self.words) == texts.map(Self.words))
    #expect(phone.chatTexts.map(Self.words) == texts.map { Self.words("> " + $0) })
    #expect(claude.commands.isEmpty)
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aQuestionOfClaudesIsNotAnsweredAndTheTextComesBack() async throws {
    let claude = try await TalkingClaude(after: "Make it friendlier", told: "status=waiting")
    let phone = try await phone(on: claude)
    phone.say("Yes, do it", in: claude.tab)
    #expect(await phone.becomes { phone.notice(in: claude.tab) != nil })
    #expect(phone.notice(in: claude.tab) == DeviceSayObstacle.waiting.notice)
    #expect(phone.box(in: claude.tab) == "Yes, do it" && phone.sent(in: claude.tab).isEmpty)
    #expect(claude.answers.isEmpty && claude.messages.isEmpty)
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aMessageWhoseConnectionDropsIsInDoubtAndNeverGoesOutASecondTime() async throws {
    let claude = try await TalkingClaude(told: "pause=1")
    let phone = try await phone(on: claude)
    phone.say("Only once", in: claude.tab)
    #expect(await claude.beginsToRead())
    try await KageE2E().dropConnections()
    #expect(
      await phone.becomes { phone.sent(in: claude.tab).first?.phase != .sending },
      "\(phone.sent(in: claude.tab))")
    #expect(phone.box(in: claude.tab).isEmpty, "it is offered again though Claude may have it")
    #expect(await phone.becomes { phone.connection?.phase == .connected })
    #expect(await phone.becomes(within: 10) { claude.messages.count > 1 } == false, "\(claude.messages)")
    #expect(claude.messages.isEmpty == !phone.sent(in: claude.tab).isEmpty, "the chat doesn't say what happened")
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func aDeviceThatMayOnlyViewIsToldSoByTheMac() async throws {
    let claude = try await TalkingClaude()
    let phone = try await phone(on: claude, mayType: false)
    phone.say("hello", in: claude.tab)
    #expect(await phone.becomes { phone.notice(in: claude.tab) != nil })
    #expect(
      phone.notice(in: claude.tab)?.text.hasPrefix("Not sent. Typing is off for this device") == true,
      "\(phone.notice(in: claude.tab)?.text ?? "")")
    #expect(phone.box(in: claude.tab) == "hello" && claude.messages.isEmpty)
    try await finish(phone, claude)
  }

  private static func words(_ text: String) -> String { text.filter { !$0.isWhitespace } }
}

extension LivePhone {
  private func place(_ tab: String) -> ProjectsFeature.OpenTab { ProjectsFeature.OpenTab(mac: mac.id, tab: tab) }

  func say(_ text: String, in tab: String) {
    store.send(.projects(.draftChanged(place(tab), text)))
    store.send(.projects(.chatSend(.sendTapped(place(tab)))))
  }

  func sent(in tab: String) -> [SentMessage] { store.withState { $0.projects.chatSend.messages(in: place(tab)) } }
  func box(in tab: String) -> String { store.withState { $0.projects.drafts[place(tab)] ?? "" } }
  func notice(in tab: String) -> ChatSendState.Notice? { store.withState { $0.projects.chatSend.notices[place(tab)] } }
}
