import Foundation
import Testing

@testable import KageMobileKit

/// Writing to Claude over a file that a message of its conversation names.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct NamedReplyTests {
  nonisolated static let first = "s1:12:34:A"
  nonisolated static let rewound = "s1:12:34:B"
  nonisolated static let cleared = "s2:56:78:C"

  private static let path = "/tmp/out/a.png"

  private func overAFile(of conversation: String = first) async throws -> (ChatSendPhone, FilesFeature.NamedFile) {
    let chat = try await ChatSendPhone.arrived(showing: ChatPages.talk(2, conversation: conversation).page(1...2))
    let file = FilesFeature.NamedFile.scripted(Self.path, on: chat.tab.mac, conversation: conversation)
    await chat.phone.send(.projects(.namedFileTapped(file)))
    try #require(chat.state.named != nil)
    return (chat, file)
  }

  private func shows(_ conversation: String, in chat: ChatSendPhone) async {
    await chat.chat(.opened(ChatPages.talk(2, conversation: conversation).page(1...2)))
  }

  @Test
  func whatWasBegunInTheChatIsSentOverTheFileAndShowsItsStateInBoth() async throws {
    let chat = try await ChatSendPhone.arrived(showing: ChatPages.talk(2, conversation: Self.first).page(1...2))
    await chat.write("Make the left one")
    let file = FilesFeature.NamedFile.scripted(Self.path, on: chat.tab.mac, conversation: Self.first)
    await chat.phone.send(.projects(.namedFileTapped(file)))
    #expect(chat.box == "Make the left one")
    await chat.write("Make the left one bigger")
    await chat.send(.sendTapped(chat.tab, over: file))
    await chat.acceptTyping()
    #expect(chat.said == ["Make the left one bigger"])
    #expect(chat.typing.said.first?.message.conversation == Self.first)
    #expect(chat.typing.said.first?.session == MacSnapshot.session(MacSnapshot.firstTab))
    #expect(chat.phases == [.sending] && chat.box.isEmpty && chat.state.named != nil)
    await chat.answer(.notTyped(.waiting))
    #expect(chat.box == "Make the left one bigger" && chat.notice == DeviceSayObstacle.waiting.notice)
    await chat.phone.send(.projects(.named(.dismiss)))
    #expect(chat.box == "Make the left one bigger" && chat.notice == DeviceSayObstacle.waiting.notice)
  }

  @Test(arguments: [rewound, cleared])
  func onceTheChatShowsAnotherConversationNothingGoesOutAndTheAppSaysWhy(_ other: String) async throws {
    let (chat, file) = try await overAFile()
    await chat.write("Yes, that one")
    await shows(other, in: chat)
    #expect(chat.state.named != nil, "the file goes away under the person's eyes")
    await chat.send(.sendTapped(chat.tab, over: file))
    await chat.acceptTyping()
    #expect(chat.said.isEmpty && chat.messages.isEmpty && chat.typing.endpoints.isEmpty)
    #expect(chat.box == "Yes, that one")
    #expect(
      chat.notice?.text.contains("The conversation changed since this file was opened") == true,
      "\(String(describing: chat.notice))")

    await chat.phone.send(.projects(.named(.dismiss)))
    await chat.tapSend()
    await chat.acceptTyping()
    #expect(chat.typing.said.map(\.message.conversation) == [other], "from the chat it goes to the new conversation")
  }

  @Test(arguments: [rewound, cleared])
  func aMessageThatWaitsForItsConnectionGoesNoFurtherOnceTheConversationIsAnother(_ other: String) async throws {
    let (chat, file) = try await overAFile()
    await chat.write("Yes, that one")
    await chat.send(.sendTapped(chat.tab, over: file))
    try #require(chat.phases == [.sending] && chat.typing.connection?.stage == .opening)
    await shows(other, in: chat)
    await chat.acceptTyping()
    #expect(chat.said.isEmpty && chat.messages.isEmpty)
    #expect(chat.box == "Yes, that one")
    #expect(chat.notice?.text.hasPrefix("Not sent. The conversation changed since this file was opened") == true)
  }

  @Test
  func aMessageThatWaitsGoesNoFurtherOnceItsChatIsNotOpenAnyMore() async throws {
    let (chat, file) = try await overAFile()
    await chat.write("Yes, that one")
    await chat.send(.sendTapped(chat.tab, over: file))
    await chat.open(ProjectsFeature.OpenTab(mac: chat.tab.mac, tab: MacSnapshot.secondTab))
    await chat.acceptTyping()
    #expect(chat.said.isEmpty && chat.messages.isEmpty)
    #expect(chat.box == "Yes, that one")
    #expect(chat.notice?.text.hasPrefix("Not sent.") == true, "\(String(describing: chat.notice))")
  }

  @Test
  func whatTheMacRefusesBecauseOfANewConversationIsNotOfferedOverTheFileAgain() async throws {
    let (chat, file) = try await overAFile()
    await chat.write("Yes, that one")
    await chat.send(.sendTapped(chat.tab, over: file))
    await chat.acceptTyping()
    await chat.answer(.notTyped(.otherConversation))
    #expect(chat.box == "Yes, that one")
    #expect(chat.notice?.text.hasSuffix("Send it from the chat to say it there.") == true)
  }

  @Test
  func onlyWhatLiesOnTopTakesATap() async throws {
    let (chat, file) = try await overAFile()
    await chat.write("Yes, that one")
    await chat.tapSend()
    #expect(chat.messages.isEmpty, "the chat under the file sent it")
    let other = FilesFeature.NamedFile.scripted("/tmp/out/b.png", on: chat.tab.mac, conversation: Self.first)
    await chat.send(.sendTapped(chat.tab, over: other))
    #expect(chat.messages.isEmpty, "a file that isn't open sent it")
    await chat.phone.send(.projects(.named(.dismiss)))
    await chat.send(.sendTapped(chat.tab, over: file))
    #expect(chat.messages.isEmpty, "a file that is closed sent it")
    #expect(chat.box == "Yes, that one" && chat.typing.endpoints.isEmpty)
  }

  @Test
  func sendingAgainOverAFileGoesToItsConversationOrStaysAsItWas() async throws {
    let (chat, file) = try await overAFile()
    await chat.write("Yes, that one")
    await chat.send(.sendTapped(chat.tab, over: file))
    await chat.acceptTyping()
    await chat.phone.after { chat.typing.end() }
    let doubtful = try #require(chat.messages.first)
    await chat.send(.sendAgainTapped(doubtful.id))
    #expect(chat.messages == [doubtful], "the chat under the file sent it again")
    await chat.send(.sendAgainTapped(doubtful.id, over: file))
    await chat.acceptTyping()
    #expect(chat.typing.said.map(\.message.conversation) == [Self.first, Self.first])
    await chat.phone.after { chat.typing.end() }
    let again = try #require(chat.messages.first)
    await shows(Self.cleared, in: chat)
    await chat.send(.sendAgainTapped(again.id, over: file))
    #expect(chat.messages.map(\.id) == [again.id], "it is gone though it wasn't sent")
    #expect(chat.notice?.text.contains("The conversation changed since this file was opened") == true)
    #expect(chat.said.count == 2)
  }

  @Test
  func aConnectionThatComesBackUnderTheFileSendsToTheSameConversation() async throws {
    let (chat, file) = try await overAFile()
    await chat.write("Yes, that one")
    await reconnect(chat, showing: Self.first)
    #expect(chat.state.named != nil && chat.box == "Yes, that one")
    await chat.send(.sendTapped(chat.tab, over: file))
    await chat.acceptTyping()
    #expect(chat.typing.said.map(\.message.conversation) == [Self.first])
  }

  @Test
  func aChatThatStartedOverUnderTheFileTakesNothingFromIt() async throws {
    let (chat, file) = try await overAFile()
    await chat.write("Yes, that one")
    await reconnect(chat, showing: Self.rewound)
    await chat.send(.sendTapped(chat.tab, over: file))
    await chat.acceptTyping()
    #expect(chat.said.isEmpty && chat.box == "Yes, that one")
    #expect(chat.notice?.text.contains("The conversation changed since this file was opened") == true)
  }

  private func reconnect(_ chat: ChatSendPhone, showing conversation: String) async {
    await chat.phone.after { chat.phone.view(chat.phone.studio).end() }
    await chat.phone.waitForConnections(.seconds(1))
    await chat.connectViews()
    await shows(conversation, in: chat)
  }

  @Test
  func theFileClosesWhenTheTabShowsItsTerminal() async throws {
    let (chat, _) = try await overAFile()
    await chat.phone.send(.projects(.macs(.element(id: chat.tab.mac, action: .faceChosen(.terminal)))))
    #expect(chat.state.named == nil)
    await chat.phone.send(
      .projects(.namedFileTapped(.scripted(Self.path, on: chat.tab.mac, conversation: Self.first))))
    #expect(chat.state.named == nil, "a late tap opens a file over the terminal")
  }
}
