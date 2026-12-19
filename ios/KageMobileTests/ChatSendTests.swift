import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatSendTests {
  private static let talk = ChatPages.talk(2)

  @Test
  func aMessageGoesOutOnceAndShowsAsSendingUntilTheConversationShowsItOnce() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("Make it friendlier")
    #expect(chat.typing.said.map(\.session) == [MacSnapshot.session(MacSnapshot.firstTab)])
    #expect(chat.typing.said.first?.message.conversation == "first")
    #expect(chat.said == ["Make it friendlier"])
    #expect(chat.box.isEmpty && chat.phases == [.sending] && chat.notice == nil)
    await chat.answer(.typedAndReturned)
    #expect(chat.phases == [.returned] && chat.messages.first?.doubt == nil, "it isn't shown as sending any more")
    await chat.chat(.added(Self.talk.saying("Make it friendlier").page(3...3)))
    #expect(chat.messages.isEmpty, "the message shows twice")
    #expect(chat.state.macs[id: chat.tab.mac]?.chat.rows?.lines.last?.text == "> Make it friendlier")
    await chat.passes(60)
    #expect(chat.said.count == 1 && chat.typing.runsInFlight == 0)
    #expect(chat.phone.problems.isEmpty, "\(chat.phone.problems)")
  }

  @Test(
    arguments: [
      ("a\tb", "a    b"), ("one\u{2028}two", "one\ntwo"), ("no\u{200B}space", "nospace"), ("e\u{301}", "\u{E9}"),
      ("  hello\n", "hello"), ("look:\n/tmp/a.png", "look: /tmp/a.png"), ("👩‍👩‍👧 hi", "👩‍👩‍👧 hi "),
    ])
  func theRowIsTheMessageAlsoWhereClaudeAlteredIt(_ written: String, _ row: String) async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say(written)
    #expect(chat.said == [written], "the Mac gets other words than the person wrote")
    await chat.answer(.typedAndReturned)
    await chat.chat(.added(Self.talk.saying(row).page(3...3)))
    #expect(chat.messages.isEmpty)
  }

  @Test
  func anotherRowIsNotTheMessage() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("go on")
    await chat.answer(.typedAndReturned)
    var talk = Self.talk.saying("go", "go on now")
    talk.rows.append(.assistant(text: "go on"))
    await chat.chat(.added(talk.page(3...5)))
    #expect(chat.phases == [.returned])
  }

  @Test
  func twoEqualMessagesNeedTwoRows() async throws {
    let chat = try await ChatSendPhone.arrived()
    for _ in 1...2 {
      await chat.say("continue")
      await chat.answer(.typedAndReturned)
    }
    let first = chat.messages.first?.id
    await chat.chat(.added(Self.talk.saying("continue").page(3...3)))
    await chat.passes(10)
    #expect(chat.messages.count == 1 && chat.messages.first?.id != first)
    await chat.chat(.added(Self.talk.saying("continue", "continue").page(4...4)))
    #expect(chat.messages.isEmpty)
  }

  @Test
  func messagesThatClaudeReadsTogetherShowTogether() async throws {
    let chat = try await ChatSendPhone.arrived(.busy)
    for text in ["first this", "then that", "and more"] {
      await chat.say(text)
      await chat.answer(.typedAndReturned)
    }
    await chat.chat(.added(Self.talk.saying("first this\n\nthen that").page(3...3)))
    #expect(chat.messages.map(\.text) == ["and more"])
  }

  @Test
  func anEarlierRowWithTheSameWordsIsNotTheMessage() async throws {
    let talk = ChatPages(rows: [.user(text: "continue", images: 0)]).saying("a", "continue")
    let chat = try await ChatSendPhone.arrived(showing: talk.page(3...3))
    await chat.say("continue")
    await chat.answer(.typedAndReturned)
    await chat.phone.send(.projects(.macs(.element(id: chat.tab.mac, action: .chat(.olderWanted)))))
    await chat.chat(.older(talk.page(1...2)))
    await chat.chat(.opened(talk.page(2...3)))
    #expect(chat.phases == [.returned], "an older message counts as the one just sent")
    await chat.chat(.added(talk.saying("continue").page(4...4)))
    #expect(chat.messages.isEmpty)
  }

  @Test
  func aRowThatComesBeforeTheAnswerShowsTheMessageAndTheAnswerChangesNothing() async throws {
    for late in [DeviceSayOutcome.notTyped(.waiting), .standsInPrompt(.waiting), .typedAndReturned] {
      let chat = try await ChatSendPhone.arrived()
      await chat.say("hello")
      await chat.chat(.added(Self.talk.saying("hello").page(3...3)))
      #expect(chat.messages.isEmpty)
      await chat.answer(late)
      #expect(chat.messages.isEmpty && chat.box.isEmpty && chat.notice == nil, "\(late)")
    }
  }

  @Test
  func theFirstMessageOfANewConversationIsFoundInTheFileItMakes() async throws {
    let chat = try await ChatSendPhone.arrived(showing: ChatPages.empty("new"))
    await chat.say("hello")
    await chat.answer(.typedAndReturned)
    #expect(chat.phases == [.returned])
    await chat.chat(.opened(ChatPages(conversation: "new:12:34", rows: []).saying("hello").page(1...1)))
    #expect(chat.messages.isEmpty)
  }
}

extension ChatSendTests {
  @Test
  func aConnectionThatDropsLeavesTheMessageAsOneThatMayHaveArrivedAndNothingGoesOutAgain() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("hello")
    await chat.phone.after { chat.typing.end() }
    #expect(chat.phases == [.unknown(.cutOff)])
    #expect(chat.messages.first?.doubt?.hasPrefix("May have arrived") == true)
    #expect(chat.box.isEmpty, "the text is offered again though Claude may have it")
    await chat.acceptTyping()
    await chat.passes(120)
    #expect(chat.said == ["hello"])
    await chat.chat(.added(Self.talk.saying("hello").page(3...3)))
    #expect(chat.messages.isEmpty, "the message came late and doesn't count")
  }

  @Test
  func sendingAgainTakesATapAndTakesThePlaceOfTheOldMessage() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("hello")
    await chat.phone.after { chat.typing.end() }
    await chat.write("a new thought")
    let old = try #require(chat.messages.first)
    await chat.send(.sendAgainTapped(old.id))
    await chat.acceptTyping()
    #expect(chat.said == ["hello", "hello"] && chat.messages.count == 1 && chat.messages.first?.id != old.id)
    #expect(chat.box == "a new thought")
    await chat.answer(.typedAndReturned)
    await chat.chat(.added(Self.talk.saying("hello").page(3...3)))
    #expect(chat.messages.isEmpty)
  }

  @Test
  func anOldMessageThatShowsBeforeItsSecondTryIsSentKeepsThatFromGoingOut() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("hello")
    await chat.phone.after { chat.typing.end() }
    await chat.send(.sendAgainTapped(try #require(chat.messages.first).id))
    await chat.chat(.added(Self.talk.saying("hello").page(3...3)))
    #expect(chat.messages.isEmpty)
    await chat.acceptTyping()
    #expect(chat.said == ["hello"], "Claude gets it twice")
    #expect(chat.box.isEmpty && chat.notice == nil)
  }

  @Test
  func aMessageInDoubtCanBeRemoved() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("hello")
    let id = try #require(chat.messages.first).id
    await chat.send(.removeTapped(id))
    #expect(chat.messages.count == 1, "a message on its way is removed")
    await chat.phone.after { chat.typing.end() }
    await chat.send(.removeTapped(id))
    #expect(chat.messages.isEmpty)
  }

  @Test
  func aMessageTheConversationNeverShowsMayHaveArrivedOnceClaudeIsNoLongerBusy() async throws {
    let chat = try await ChatSendPhone.arrived(.busy)
    await chat.say("hello")
    await chat.answer(.typedAndReturned)
    await chat.passes(120, .busy)
    #expect(chat.phases == [.returned], "Claude hasn't come to it yet")
    await chat.passes(60, .idle)
    #expect(chat.phases == [.unknown(.notShown)])
    #expect(chat.messages.first?.doubt?.hasPrefix("May have arrived") == true)
    await chat.chat(.added(Self.talk.saying("hello").page(3...3)))
    #expect(chat.messages.isEmpty)
  }

  @Test
  func aMessageWhoseConversationWasLeftMayHaveArrived() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("hello")
    await chat.answer(.typedAndReturned)
    await chat.chat(.opened(ChatPages.talk(1, conversation: "second").page(1...1)))
    #expect(chat.phases == [.unknown(.movedOn)])
    await chat.say("to the second")
    #expect(chat.typing.said.last?.message.conversation == "second")
  }
}

extension ChatSendTests {
  @Test
  func theBoxStaysUsableWhileAMessageIsOnItsWayAndTheNextOneWaitsForATap() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("one")
    await chat.write("two")
    await chat.tapSend()
    #expect(chat.said == ["one"] && chat.box == "two" && chat.messages.count == 1)
    await chat.answer(.typedAndReturned)
    #expect(chat.said == ["one"], "the next one goes out without a tap")
    await chat.tapSend()
    #expect(chat.said == ["one", "two"] && chat.box.isEmpty)
  }

  @Test
  func everyTabKeepsItsOwnTextAndMessages() async throws {
    let chat = try await ChatSendPhone.arrived()
    let other = ProjectsFeature.OpenTab(mac: chat.tab.mac, tab: MacSnapshot.secondTab)
    await chat.say("sent here")
    await chat.write("half a thought")
    await chat.open(other, showing: ChatPages.talk(1, conversation: "second").saying("sent here").page(1...2))
    #expect(chat.state.drafts[other] == nil && chat.state.chatSend.messages(in: other).isEmpty)
    #expect(chat.phases == [.sending], "looking at another chat gives the message up")
    await chat.answer(.typedAndReturned)
    #expect(chat.phases == [.returned])
    await chat.open(chat.tab, showing: Self.talk.saying("sent here").page(1...3))
    #expect(chat.messages.isEmpty && chat.box == "half a thought")
  }

  @Test
  func theTextOutlivesTheLockAndAMessageOnItsWayIsInDoubt() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("on its way")
    await chat.write("half a thought")
    await chat.phone.send(.scenePhaseChanged(.background))
    #expect(chat.phases == [.unknown(.cutOff)] && chat.box == "half a thought")
    #expect(chat.said.count == 1)
  }

  @Test
  func forgettingAMacForgetsWhatWasWrittenForIt() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("on its way")
    await chat.phone.after { chat.typing.end() }
    #expect(chat.phases == [.unknown(.cutOff)])
    await chat.phone.send(.projects(.forgetFinished(chat.tab.mac, .success(()))))
    #expect(chat.state.chatSend == ChatSendState())
  }

  @Test
  func afterFiveMinutesAMessageAsksForFaceIDAndGoesOutOnceItIsGiven() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.phone.wait(TypingPhone.fiveMinutes)
    await chat.write("hello")
    await chat.tapSend()
    #expect(chat.phone.biometrics.isAsking && chat.phases == [.sending] && chat.said.isEmpty)
    await chat.phone.after { chat.phone.biometrics.succeed() }
    await chat.acceptTyping()
    #expect(chat.said == ["hello"])
  }

  @Test
  func whatIsWrittenStaysInMemory() throws {
    let ios = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let storing = /UserDefaults|AppStorage|SceneStorage|fileStorage|createFile|FileHandle\(for|\.write\(to/
    for folder in ["KageMobile", "KageMobileKit"] {
      let files = try #require(
        FileManager.default.enumerator(at: ios.appending(path: folder), includingPropertiesForKeys: nil))
      let sources = files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
      #expect(!sources.isEmpty)
      for source in sources {
        #expect(
          try String(contentsOf: source, encoding: .utf8).firstMatch(of: storing) == nil, "\(source.lastPathComponent)")
      }
    }
  }

  nonisolated static let sent = [
    "!rm x", "/Users/me/a file", "a /clear", String(repeating: "a", count: 15_000),
    "first" + String(repeating: "\nline", count: 99),
  ]

  @Test(arguments: sent)
  func wordsGoOutAsTheyAre(_ text: String) async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say(text)
    #expect(chat.said == [text])
  }
}
