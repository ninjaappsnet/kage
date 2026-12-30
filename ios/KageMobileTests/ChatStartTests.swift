import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatStartTests {
  @Test(
    .timeLimit(.minutes(1)),
    arguments: [(TypingPhone.worktree, "work"), (ChatStartPhone.feature, "work"), (ChatStartPhone.folder, "personal")])
  func everyPlaceStartsAClaudeOfItsOwnAsTheAccountTheMacWouldUse(_ place: String, _ account: String) async throws {
    let start = try await ChatStartPhone.arrived(in: place)
    #expect(start.isBoxOpen && start.content?.account == account)
    #expect(start.content?.accounts == [MacSnapshot.work, MacSnapshot.personal])
    await start.say("Make it friendlier")
    guard case .startClaude(let worktree, _, let asked)? = start.asked.first else {
      Issue.record("sent \(start.phone.requests)")
      return
    }
    #expect(worktree == place && asked == account && start.phone.requests.count == 1)
    #expect(start.content?.isOpening == true && start.phone.biometrics.asked == 1)
    #expect(start.phone.problems == [])
  }

  @Test(.timeLimit(.minutes(1)))
  func thePersonPicksTheAccount() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.send(.accountPicked(start.place, "work"))
    #expect(start.content?.account == "work" && start.content?.mayPickAccount == true)
    await start.say("hello")
    guard case .startClaude(_, _, "work")? = start.asked.first else {
      Issue.record("sent \(start.phone.requests)")
      return
    }
    await start.answer(.failure(KageSSHError.closed))
    #expect(start.content?.mayPickAccount == false, "the tab may be there, with the account it has")
    await start.send(.accountPicked(start.place, "personal"))
    #expect(start.content?.account == "work")
  }

  @Test(.timeLimit(.minutes(1)))
  func oneAccountIsNothingToPickFrom() async throws {
    let start = try await ChatStartPhone.arrived(on: .thatStartsClaude().with(accounts: [MacSnapshot.personal]))
    #expect(start.content?.accounts == [] && start.content?.account == "personal")
    await start.say("hello")
    #expect(start.asked.count == 1)
  }

  @Test(.timeLimit(.minutes(1)))
  func anAccountThatIsGoneIsNotAskedFor() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.write("hello")
    await start.phone.refresh(studio: .thatStartsClaude().with(accounts: [MacSnapshot.work]).starting(as: "work"))
    await start.send(.accountPicked(start.place, "personal"))
    await start.tapSend()
    #expect(start.asked.isEmpty && start.typing.endpoints.isEmpty)
    #expect(start.start?.notice?.text == "Nothing was sent. That Claude account isn't on Studio any more.")
    #expect(start.content?.text == "hello" && start.content?.account == "work")
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      "/clear", String(repeating: "a", count: 15_001), "first" + String(repeating: "\nline", count: 100),
    ])
  func whatAChatDoesNotSendStartsNothing(_ text: String) async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say(text)
    #expect(start.phone.requests.isEmpty && start.typing.endpoints.isEmpty)
    #expect(start.content?.text == text && start.start?.notice != nil)
    await start.write(text + "!")
    #expect(start.start?.notice == nil)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [59, 60])
  func theFirstMessageGoesOutByItselfOnlyWithinItsMinuteThoughNothingRanMeanwhile(_ seconds: Int) async throws {
    let start = try await ChatStartPhone.waiting()
    start.phone.suspend(for: .seconds(seconds))
    await start.isReady()
    #expect(start.said == (seconds < 60 ? ["hello"] : []))
    #expect(start.start?.isWaiting != true)
    guard seconds == 60 else { return }
    #expect(start.draft == "hello" && start.notice == ChatSendState.Notice.readyNow.text)
  }

  @Test(.timeLimit(.minutes(1)))
  func emptyWordsStartNothing() async throws {
    let start = try await ChatStartPhone.arrived()
    #expect(start.content?.maySend == false)
    await start.say(" \n ")
    #expect(start.content?.maySend == false && start.phone.requests.isEmpty && start.start?.notice == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func theTabIsOnScreenAsAChatBeforeTheMacListsItAndSaysThatClaudeIsStarting() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("Make it friendlier")
    await start.answer(.open)
    #expect(!start.isBoxOpen && start.isOnScreen, "\(String(describing: start.state.openTab))")
    #expect(start.draft == "Make it friendlier" && start.start?.isWaiting == true)
    #expect(start.chat?.place == .starting(nil))
    let chat = try #require(start.mac.chats.last)
    #expect(chat.session == MacSnapshot.session(start.tab.tab) && chat.reportsStart && chat.lastRow == nil)
    #expect(start.said.isEmpty && start.notice == nil)
    await start.isListed()
    #expect(start.isOnScreen && start.mac.chats.count == 1, "the first snapshot closes the chat")
    #expect(start.phone.problems == [])
  }

  nonisolated static let words = [
    "Make it friendlier", "one\ntwo\n\nthree", "!not a command", "  caf\u{E9} 👩‍👩‍👧  ",
    String(repeating: "a", count: 15_000),
  ]

  @Test(.timeLimit(.minutes(1)), arguments: words)
  func theFirstMessageGoesOutOnceInThePersonsOwnWordsWhenTheChatOpensEmpty(_ text: String) async throws {
    let start = try await ChatStartPhone.waiting(text)
    #expect(start.said.isEmpty && start.draft == text)
    await start.isReady()
    #expect(start.typing.said.map(\.session) == [MacSnapshot.session(start.tab.tab)])
    #expect(start.said == [text] && start.typing.said.first?.message.conversation == "new")
    #expect(start.draft.isEmpty && start.state.chatSend.messages(in: start.tab).map(\.phase) == [.sending])
    await start.isListed()
    await start.answerSaying(.typedAndReturned)
    await start.frame(.opened(ChatPages(conversation: "new:12:34", rows: []).saying(text).page(1...1)))
    #expect(start.state.chatSend.messages.isEmpty && start.notice == nil)
    await start.passes(120)
    #expect(start.said.count == 1 && start.asked.count == 1)
    #expect(start.phone.biometrics.asked == 1, "\(start.phone.problems)")
  }

  enum Row: CaseIterable { case beforeTheAnswer, afterTheAnswer, afterTheChatCameBack }

  @Test(.timeLimit(.minutes(1)), arguments: Row.allCases)
  func theFirstMessageIsNeverInDoubtWheneverItsFileAppears(_ row: Row) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isReady()
    let said = ChatPages(conversation: "new:12:34", rows: []).saying("hello").page(1...1)
    if row == .beforeTheAnswer { await start.frame(.opened(said)) }
    await start.answerSaying(.typedAndReturned)
    #expect(start.state.chatSend.messages(in: start.tab).allSatisfy { $0.doubt == nil })
    if row == .afterTheChatCameBack {
      await start.phone.after { start.mac.end() }
      await start.phone.waitForConnections(.seconds(1))
      await start.phone.after { start.mac.accept() }
      await start.phone.after { start.mac.answer(.success(start.listing().answer)) }
      #expect(start.state.chatSend.messages(in: start.tab).allSatisfy { $0.doubt == nil })
    }
    if row != .beforeTheAnswer { await start.frame(.opened(said)) }
    #expect(start.state.chatSend.messages.isEmpty && start.notice == nil && start.draft.isEmpty)
    #expect(start.chat?.lines.map(\.text) == ["> hello"])
  }

  @Test(.timeLimit(.minutes(1)))
  func theTabStaysAChatThoughKageKnowsOfNoClaudeInIt() async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isReady()
    await start.answerSaying(.typedAndReturned)
    await start.frame(.opened(ChatPages(conversation: "new:1:2", rows: []).saying("hello").page(1...1)))
    await start.isListed(reporting: false)
    #expect(start.isOnScreen && start.mac.chats.count == 1)
    await start.open(nil)
    await start.open(start.tab)
    #expect(start.isOnScreen && start.mac.chats.last?.session == MacSnapshot.session(start.tab.tab))
    await start.phone.send(.projects(.macs(.element(id: start.tab.mac, action: .faceChosen(.terminal)))))
    #expect(!start.isOnScreen && start.state.macs[id: start.tab.mac]?.canSwitchFace == true)
    let other = ProjectsFeature.OpenTab(mac: start.tab.mac, tab: MacSnapshot.firstTab)
    await start.open(other)
    #expect(start.state.macs[id: other.mac]?.face(of: other.tab) == .terminal, "a shell shows as a chat")
  }

  @Test(.timeLimit(.minutes(1)))
  func aStartNeedsOneFaceIDAlsoWhenTypingWasLocked() async throws {
    let start = try ChatStartPhone()
    await start.phone.arrive(studio: .thatStartsClaude())
    await start.phone.wait(TypingPhone.fiveMinutes)
    await start.send(.newTapped(start.place))
    await start.say("hello")
    #expect(start.phone.biometrics.isAsking && start.asked.isEmpty)
    await start.phone.after { start.phone.biometrics.succeed() }
    await start.acceptTyping()
    await start.answer(.open)
    await start.cover(false)
    await start.isReady()
    #expect(start.said == ["hello"] && start.phone.biometrics.asked == 2)
  }

  @Test(.timeLimit(.minutes(1)))
  func theNextConversationInTheFolderGetsATabOfItsOwn() async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    await start.isReady()
    await start.answerSaying(.typedAndReturned)
    await start.send(.newTapped(start.place))
    #expect(start.isBoxOpen && start.content?.text.isEmpty == true)
    await start.say("another")
    #expect(Set(start.tabs).count == 2, "\(start.tabs)")
  }

  @Test(.timeLimit(.minutes(1)))
  func anOlderKageIsToBeUpdated() async throws {
    let start = try await ChatStartPhone.arrived(on: .thatStartsClaude().starting(as: nil))
    #expect(!start.isBoxOpen && start.phone.requests.isEmpty)
    #expect(start.phone.alertMessage == "Update Kage on Studio to start a conversation from this device.")
  }

  @Test(.timeLimit(.minutes(1)))
  func aDeviceThatMayOnlyViewIsToldSo() async throws {
    for isRefusedByTheGate in [true, false] {
      let start = try await ChatStartPhone.arrived()
      if isRefusedByTheGate {
        await start.say("hello")
        await start.answer(.success(.refused(.needsTypingKey)))
      } else {
        await start.write("hello")
        await start.send(.sendTapped(start.place))
        await start.phone.after { start.typing.refuse(KageSSHError.notAccepted) }
      }
      #expect(
        start.start?.notice?.text == "Nothing was sent. " + TypingLockFeature.viewOnly(on: "Studio"),
        "\(start.start?.notice?.text ?? "")")
      #expect(start.isBoxOpen && start.content?.text == "hello" && start.content?.maySend == true)
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func whatIsWrittenStaysWithItsFolder() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.write("half a thought")
    await start.send(.shownChanged(nil))
    let other = MacWorktree(mac: start.place.mac, worktree: ChatStartPhone.feature)
    await start.send(.newTapped(other))
    #expect(ChatStartContent(start.state, other)?.text.isEmpty == true)
    await start.send(.shownChanged(nil))
    await start.send(.newTapped(start.place))
    #expect(start.content?.text == "half a thought")
    await start.phone.send(.projects(.forgetFinished(start.place.mac, .success(()))))
    #expect(start.state.chatStart.starts.isEmpty && start.state.chatStart.shown == nil)
  }

  @Test
  func theMacSaysWhichAccountANewTabGets() throws {
    let json = #"""
      {"machineName":"m","repositories":[{"id":"r","name":"r","worktrees":[
      {"id":"a","name":"a","newTabClaudeAccountID":"work"},{"id":"b","name":"b"}]}]}
      """#
    let snapshot = try MacSnapshot.decode(Data(json.utf8))
    #expect(snapshot.worktree("a")?.newTabClaudeAccountID == "work")
    #expect(snapshot.worktree("b")?.newTabClaudeAccountID == nil)
  }
}
