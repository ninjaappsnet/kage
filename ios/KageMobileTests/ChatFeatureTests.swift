import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatFeatureTests {
  @Test
  func aTabWithClaudeOpensAsAChatAndItsTerminalIsNotWatched() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(3).page(1...3))
    #expect(phone.state.face == .chat)
    #expect(phone.mac.chats.map(\.session) == [MacSnapshot.session(MacSnapshot.firstTab)])
    #expect(phone.mac.channels.isEmpty, "the terminal is watched behind the chat")
    #expect(phone.chat.title == "claude")
    #expect(phone.chat.place == .lines)
    #expect(phone.chatTexts == ["first 1", "first 2", "first 3"])
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test
  func newMessagesAppearByThemselves() async {
    let talk = ChatPages.talk(4)
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(1...2))
    await phone.theMac { $0.sendChat(.added(talk.page(3...3))) }
    #expect(phone.chatTexts == ["first 1", "first 2", "first 3"])
    await phone.theMac { $0.sendChat(.added(talk.page(4...4))) }
    #expect(phone.chatTexts == ["first 1", "first 2", "first 3", "first 4"])
    #expect(phone.mac.allChats.count == 1)
  }

  @Test
  func olderMessagesAreAskedForOnceAndLandAboveTheOthersUntilTheFirstIsShown() async {
    let talk = ChatPages.talk(6)
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(5...6))
    #expect(phone.chat.hasOlder)
    await phone.send(.chat(.olderWanted))
    await phone.send(.chat(.olderWanted))
    #expect(phone.chatAsks == [.older(conversation: "first", before: 40)])
    await phone.theMac { $0.sendChat(.older(talk.page(3...4))) }
    #expect(phone.chatTexts == ["first 3", "first 4", "first 5", "first 6"])

    await phone.send(.chat(.olderWanted))
    #expect(phone.chatAsks.last == .older(conversation: "first", before: 20))
    await phone.theMac { $0.sendChat(.older(talk.page(1...2))) }
    #expect(phone.chatTexts.first == "first 1")
    #expect(!phone.chat.hasOlder)
    await phone.send(.chat(.olderWanted))
    #expect(phone.chatAsks.count == 2, "asks for messages before the first one")
  }

  @Test
  func aPageThatBringsNoLineIsFollowedByTheNextOneByItself() async {
    let talk = ChatPages(rows: [
      .assistant(text: "one"), .result(toolUseID: "hidden", isError: false, isHidden: true),
      .result(toolUseID: "gone", isError: false, isHidden: false), .assistant(text: "four"),
    ])
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(3...3))
    #expect(phone.chat.place == .loading, "says there are no messages though older ones are left")
    #expect(phone.chatAsks == [.older(conversation: "first", before: 20)])
    await phone.theMac { $0.sendChat(.older(talk.page(2...2))) }
    #expect(phone.chatAsks.last == .older(conversation: "first", before: 10))
    await phone.theMac { $0.sendChat(.older(talk.page(1...1))) }
    #expect(phone.chatTexts == ["one"])
    #expect(phone.chatAsks.count == 2)
  }

  @Test
  func framesOfAChannelTheAppHasLeftChangeNothing() async throws {
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(2).page(1...2))
    let left = try #require(phone.state.chat.channel?.number)
    await phone.send(.viewed(.tab(MacSnapshot.secondTab)))
    #expect(phone.chatTexts.isEmpty, "the first tab's messages show in the second tab")
    let other = ChatPages.talk(2, conversation: "second")
    await phone.theMac { $0.sendChat(.opened(other.page(1...1))) }
    #expect(phone.chatTexts == ["second 1"])

    let before = phone.state
    let late: [DeviceChatFrame] = [
      .opened(ChatPages.talk(3).page(1...3)), .added(other.page(2...2)), .older(ChatPages.empty("second")),
      .unreadable, .ended,
    ]
    for frame in late {
      await phone.send(.chat(.frame(.init(channel: left, frame: frame))))
      #expect(phone.state == before, "a late \(frame) changes the chat")
    }
    await phone.send(.chat(.channelEnded(.init(channel: left, problem: .failed))))
    #expect(phone.state == before)
    #expect(phone.mac.chats.map(\.session) == [MacSnapshot.session(MacSnapshot.secondTab)])
  }

  @Test
  func afterADropTheShownMessagesStayAndTheNewOnesJoinThemWhenTheyReachThem() async {
    let talk = ChatPages.talk(8)
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(1...4))
    await phone.dropAndClose()
    #expect(phone.chatTexts.count == 4, "the messages went away with the connection")
    #expect(phone.chat.status?.text == "Not live. The Mac closed the connection. Trying again…")
    await phone.reconnect()
    #expect(phone.chat.status == ChatContent.Status(text: "Loading the chat…", isWorking: true))
    await phone.theMac { $0.sendChat(.opened(talk.page(4...6))) }
    #expect(phone.chatTexts == (1...6).map { "first \($0)" })
    #expect(phone.chat.status == nil)
    #expect(phone.mac.allChats.count == 2)
  }

  @Test
  func theMacIsToldWhichMessageTheChatHasLast() async {
    let talk = ChatPages.talk(8)
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(3...4))
    #expect(phone.mac.allChats.map(\.lastRow) == [nil])
    await phone.theMac { $0.sendChat(.added(talk.page(5...6))) }
    await phone.send(.chat(.olderWanted))
    await phone.theMac { $0.sendChat(.older(talk.page(1...2))) }
    #expect(phone.chatTexts.count == 6)
    await phone.dropAndClose()
    await phone.reconnect()
    let last = DeviceChatLastRow(conversation: "first", upTo: 60, mark: talk.mark(6))
    #expect(phone.mac.allChats.map(\.lastRow) == [nil, last])

    await phone.theMac { $0.endChats(throwing: KageSSHError.closed) }
    await phone.nextSnapshot(.withClaude())
    #expect(phone.mac.allChats.map(\.lastRow) == [nil, last, last], "forgot it on a channel that brought nothing")
    await phone.theMac { $0.sendChat(.opened(talk.page(6...8))) }
    #expect(phone.chatTexts == (1...8).map { "first \($0)" })
    await phone.dropAndClose()
    await phone.wait(.seconds(1))
    await phone.reconnect()
    let joined = DeviceChatLastRow(conversation: "first", upTo: 80, mark: talk.mark(8))
    #expect(phone.mac.allChats.last?.lastRow == joined, "names the last message from before the drop")
    await phone.send(.viewed(.tab(MacSnapshot.secondTab)))
    #expect(phone.mac.allChats.last?.lastRow == nil, "names a message of another tab")
  }

  @Test
  func messagesClaudeCutWhileTheAppWasAwayAreGoneAndOlderOnesStillLoad() async {
    let next = ChatPages.talk(7, conversation: "first, cut")
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(5).page(2...5))
    await phone.dropAndClose()
    await phone.reconnect()
    await phone.theMac { $0.sendChat(.opened(next.page(6...7))) }
    #expect(phone.chatTexts == ["first, cut 6", "first, cut 7"], "messages that were cut stay")
    #expect(phone.chat.hasOlder)
    await phone.send(.chat(.olderWanted))
    #expect(phone.chatAsks == [.older(conversation: "first, cut", before: 50)])
    await phone.theMac { $0.sendChat(.older(next.page(1...5))) }
    #expect(phone.chatTexts == (1...7).map { "first, cut \($0)" })
  }

  @Test(arguments: [
    (from: 1, shows: 1...8), (from: 3, shows: 2...8), (from: 5, shows: 2...8), (from: 6, shows: 6...8),
  ])
  func afterADropTheShownMessagesStayUnlessOneIsMissingBeforeTheNewOnes(from: Int, shows: ClosedRange<Int>) async {
    let talk = ChatPages.talk(8)
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(2...4))
    await phone.dropAndClose()
    await phone.reconnect()
    await phone.theMac { $0.sendChat(.opened(talk.page(from...8))) }
    #expect(phone.chatTexts == shows.map { "first \($0)" })
    #expect(phone.state.chat.rows?.from == Int64(shows.lowerBound - 1) * ChatPages.rowLength)
  }

  @Test
  func afterADropMessagesThatLeaveAGapReplaceTheShownOnes() async {
    let talk = ChatPages.talk(8)
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(1...3))
    await phone.dropAndClose()
    await phone.reconnect()
    await phone.theMac { $0.sendChat(.opened(talk.page(5...8))) }
    #expect(phone.chatTexts == (5...8).map { "first \($0)" }, "message 4 is missing and nothing says so")
    #expect(phone.chat.hasOlder)
    await phone.send(.chat(.olderWanted))
    #expect(phone.chatAsks == [.older(conversation: "first", before: 40)])
  }

  @Test
  func anOlderPageThatDoesNotEndWhereTheChatBeginsIsIgnored() async {
    let talk = ChatPages.talk(8)
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(5...8))
    for page in [talk.page(1...3), talk.page(3...5), ChatPages.talk(4, conversation: "second").page(1...4)] {
      await phone.send(.chat(.olderWanted))
      await phone.theMac { $0.sendChat(.older(page)) }
      #expect(phone.chatTexts == (5...8).map { "first \($0)" })
    }
    #expect(phone.chatAsks.count == 3, "never asks again after an older page that didn't fit")
  }

  @Test
  func anotherConversationEndsTheWaitForOlderMessagesOfTheOneBefore() async {
    let next = ChatPages.talk(4, conversation: "second")
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(8).page(5...8))
    await phone.send(.chat(.olderWanted))
    await phone.theMac { $0.sendChat(.opened(next.page(3...4))) }
    #expect(phone.chatTexts == ["second 3", "second 4"])
    await phone.send(.chat(.olderWanted))
    #expect(phone.chatAsks.last == .older(conversation: "second", before: 20), "never loads older messages again")
    await phone.theMac { $0.sendChat(.older(next.page(1...2))) }
    #expect(phone.chatTexts == (1...4).map { "second \($0)" })
  }

  @Test
  func newMessagesThatLeaveAGapAreNotShownAndTheChatIsOpenedAgain() async {
    let talk = ChatPages.talk(8)
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(1...2))
    await phone.theMac { $0.sendChat(.added(talk.page(4...4))) }
    #expect(phone.chatTexts == ["first 1", "first 2"])
    #expect(phone.mac.chats.isEmpty)
    #expect(phone.chat.status?.text == "The Mac couldn't show this chat. Trying again…")
    await phone.nextSnapshot(.withClaude())
    #expect(phone.mac.allChats.count == 2)
    await phone.theMac { $0.sendChat(.opened(talk.page(2...5))) }
    #expect(phone.chatTexts == (1...5).map { "first \($0)" })
    #expect(phone.chat.status == nil)
  }

  @Test
  func aTabWhoseSessionWasReplacedFollowsTheNewOne() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(2).page(1...2))
    var snapshot = MacSnapshot.withClaude()
    let session = "supa-" + MacSnapshot.secondTab.lowercased()
    snapshot.repositories[0].worktrees[0].tabs[0].session = session
    await phone.nextSnapshot(snapshot)
    #expect(phone.mac.chats.map(\.session) == [session])
    #expect(phone.mac.allChats.count == 2)
  }

  @Test
  func theTerminalIsOneTapAwayAndEachTabRemembersWhatItShows() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(2).page(1...2))
    await phone.send(.faceChosen(.terminal))
    #expect(phone.state.face == .terminal)
    #expect(phone.mac.chats.isEmpty, "the chat goes on behind the terminal")
    #expect(phone.mac.channels.map(\.session) == [MacSnapshot.session(MacSnapshot.firstTab)])
    await phone.theMac { $0.send(.screen("one")) }
    #expect(phone.session.isLive)

    await phone.send(.viewed(.tab(MacSnapshot.secondTab)))
    #expect(phone.state.face == .chat)
    await phone.send(.viewed(.projects))
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    #expect(phone.state.face == .terminal, "the tab forgot that it shows its terminal")
    await phone.send(.faceChosen(.chat))
    #expect(phone.mac.channels.isEmpty)
    #expect(phone.shown.isEmpty, "the terminal's last screen stays behind the chat")
    #expect(phone.mac.chats.map(\.session) == [MacSnapshot.session(MacSnapshot.firstTab)])
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test
  func claudeStartingOrLeavingWhileATabIsOnScreenDoesNotSwitchWhatItShows() async {
    let phone = PhoneWithMac()
    await phone.connect(answering: .studio())
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    #expect(phone.state.face == .terminal)
    #expect(!phone.state.canSwitchFace)
    await phone.nextSnapshot(.withClaude())
    #expect(phone.state.face == .terminal)
    #expect(phone.state.canSwitchFace, "the chat isn't offered")
    await phone.send(.faceChosen(.chat))
    await phone.theMac { $0.sendChat(.opened(ChatPages.talk(1).page(1...1))) }
    await phone.nextSnapshot(.studio())
    #expect(phone.state.face == .chat)
    #expect(phone.chatTexts == ["first 1"])
    #expect(phone.mac.chats.count == 1)
  }

  @Test
  func aTabOpenedBeforeItsMacAnsweredShowsItsChatOnceTheSnapshotListsIt() async {
    let phone = PhoneWithMac(snapshot: nil)
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    #expect(phone.state.face == nil)
    await phone.connect(answering: .withClaude())
    #expect(phone.state.face == .chat)
    #expect(phone.mac.chats.count == 1)
    #expect(phone.chat.place == .loading)
  }

  @Test
  func whileTheChatShowsTypingHasNoSession() async throws {
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let mac = try list.add(.studio())
    let phone = PhoneWithMacs([mac], list: list)
    await phone.send(.onScreenChanged(true))
    await phone.connect(mac, answering: .withClaude(in: [MacSnapshot.firstTab]))
    await phone.send(.tabOpened(.init(mac: mac.id, tab: MacSnapshot.firstTab)))
    #expect(phone.state.macs[id: mac.id]?.face == .chat)
    #expect(phone.state.typing.surroundings.shown == nil, "typing would open the session behind the chat")
    await phone.send(.macs(.element(id: mac.id, action: .faceChosen(.terminal))))
    #expect(phone.state.typing.surroundings.shown?.session == MacSnapshot.session(MacSnapshot.firstTab))
    await phone.send(.macs(.element(id: mac.id, action: .faceChosen(.chat))))
    #expect(phone.state.typing.surroundings.shown == nil)
  }

  @Test(arguments: [
    (MacSnapshot.Activity.busy, ChatContent.Status?.some(.init(text: "Claude is working…", isWorking: true))),
    (.awaitingInput, .init(text: "Claude is waiting for you.", offersTerminal: true)),
    (.compacting, .init(text: "Compacting the conversation…", isWorking: true)),
    (.error, .init(text: "Claude stopped with an error.", offersTerminal: true)), (.idle, nil),
  ])
  func theLineUnderTheChatSaysWhatClaudeDoes(activity: MacSnapshot.Activity, status: ChatContent.Status?) async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(1).page(1...1))
    await phone.nextSnapshot(.withClaude(activity))
    #expect(phone.chat.status == status)
  }

  @Test(arguments: [
    ("https://example.com/a", true), ("HTTP://example.com", true), ("file:///etc/hosts", false),
    ("supacode://settings", false), ("tel:123", false), ("javascript:alert(1)", false), ("notes.md", false),
    ("https:///nowhere", false),
  ])
  func onlyWebPagesOpenFromAMessage(address: String, opens: Bool) throws {
    #expect(ChatLinks.opens(try #require(URL(string: address))) == opens)
  }
}
