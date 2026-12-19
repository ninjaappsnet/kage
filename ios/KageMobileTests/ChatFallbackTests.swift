import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatFallbackTests {
  private static let changedFormat =
    "This conversation can't be read. Claude Code on this Mac may have changed its format."

  @Test
  func anEntryKageDoesNotUnderstandIsOneLineAndTheRestOfTheChatGoesOn() async {
    let talk = ChatPages(rows: [.assistant(text: "before"), .notShown, .assistant(text: "after")])
    let phone = PhoneWithMac()
    await phone.openChat(showing: talk.page(1...2))
    await phone.theMac { $0.sendChat(.added(talk.page(3...3))) }
    #expect(phone.chatTexts == ["before", "not shown", "after"])
    #expect(phone.chat.status == nil)
  }

  @Test
  func aConversationThatCannotBeReadSaysWhyAndIsShownOnceOneCan() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(2).page(1...2))
    await phone.theMac { $0.sendChat(.unreadable) }
    #expect(phone.chat.place == .unavailable(Self.changedFormat))
    #expect(phone.chatTexts.isEmpty)
    await phone.theMac { $0.endChats(throwing: KageSSHError.closed) }
    #expect(phone.chat.place == .unavailable(Self.changedFormat), "the reason went away with the channel")
    await phone.nextSnapshot(.withClaude())
    #expect(phone.chat.place == .unavailable(Self.changedFormat))
    await phone.theMac { $0.sendChat(.opened(ChatPages.talk(1, conversation: "second").page(1...1))) }
    #expect(phone.chatTexts == ["second 1"])
  }

  @Test
  func anEmptyChatThatCannotBeReadOpensAgainOnTheSameConnection() async {
    let talk = ChatPages(rows: [.notShown, .assistant(text: "now")])
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.empty("first"))
    await phone.theMac { $0.sendChat(.unreadable) }
    #expect(phone.chat.place == .unavailable(Self.changedFormat))
    await phone.theMac { $0.sendChat(.opened(talk.page(1...2))) }
    #expect(phone.chatTexts == ["not shown", "now"] && phone.chat.status == nil)
    await phone.theMac { $0.sendChat(.unreadable) }
    #expect(phone.chat.place == .unavailable(Self.changedFormat) && phone.chatTexts.isEmpty)
    await phone.theMac { $0.sendChat(.opened(talk.page(1...2))) }
    #expect(phone.chatTexts == ["not shown", "now"] && phone.chat.status == nil)
    #expect(phone.mac.allChats.count == 1)
  }

  @Test
  func afterClaudeEndedTheChatStaysAndSaysSoUntilANewClaudeRuns() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.talk(2).page(1...2))
    await phone.wait(.seconds(10))
    await phone.theMac { $0.sendChat(.ended) }
    let ended = ChatContent.Status(text: "Claude has ended.", offersTerminal: true)
    #expect(phone.chat.status == ended)
    #expect(phone.chatTexts == ["first 1", "first 2"])
    #expect(phone.mac.chats.isEmpty)
    await phone.theMac { $0.answer(.success(MacSnapshot.withClaude().answer)) }
    #expect(phone.mac.allChats.count == 1, "opened again because of a snapshot asked for before Claude ended")
    await phone.nextSnapshot(.studio())
    #expect(phone.mac.allChats.count == 1)
    #expect(phone.chat.status == ended)
    #expect(phone.state.face == .chat)

    await phone.nextSnapshot(.withClaude())
    #expect(phone.mac.allChats.count == 2)
    #expect(phone.chat.status == ended, "the reason flickers while the new chat loads")
    await phone.theMac { $0.sendChat(.opened(ChatPages.talk(1, conversation: "second").page(1...1))) }
    #expect(phone.chatTexts == ["second 1"])
    #expect(phone.chat.status == nil)
  }

  @Test
  func aMacWhoseKageIsTooOldSaysSoAndIsAskedAgainOnlyOnANewConnection() async {
    let phone = PhoneWithMac()
    await phone.openChat()
    let tooOld = SessionWatchProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.unknownAction.message)
    await phone.theMac { $0.endChats(throwing: tooOld) }
    #expect(phone.chat.place == .unavailable("Update Kage on this Mac to see chats."))
    for _ in 1...3 { await phone.nextSnapshot(.withClaude()) }
    #expect(phone.mac.allChats.count == 1, "an old Kage is asked again and again")

    await phone.send(.faceChosen(.terminal))
    #expect(phone.mac.channels.count == 1)
    await phone.send(.faceChosen(.chat))
    await phone.theMac { $0.endChats(throwing: tooOld) }
    await phone.dropAndClose()
    await phone.reconnect()
    #expect(phone.mac.chats.count == 1)
    await phone.theMac { $0.sendChat(.opened(ChatPages.talk(1).page(1...1))) }
    #expect(phone.chatTexts == ["first 1"])
  }

  @Test(arguments: [
    (DeviceGateRefusal.unknownTarget.message, "Kage found no running Claude in this tab."),
    (DeviceGateRefusal.kageNotRunning.message, "Kage isn't running on this Mac."),
    ("", "The Mac couldn't show this chat. Trying again…"),
  ])
  func aRefusalSaysWhyAndTheNextSnapshotTriesAgain(refusal: String, shown: String) async {
    let phone = PhoneWithMac()
    await phone.openChat()
    await phone.theMac { $0.endChats(throwing: SessionWatchProblem.refused(exitStatus: 77, reason: refusal)) }
    #expect(phone.chat.place == .unavailable(shown))
    #expect(phone.state.phase == .connected)
    await phone.nextSnapshot(.withClaude())
    #expect(phone.mac.chats.count == 1)
    #expect(phone.chat.place == .unavailable(shown))
  }

  @Test
  func aConversationWithoutAMessageYetSaysSoUntilTheFirstOneComes() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: ChatPages.empty("session"))
    #expect(phone.chat.place == .empty)
    await phone.theMac { $0.sendChat(.opened(ChatPages.talk(1, conversation: "session 1 2").page(1...1))) }
    #expect(phone.chat.place == .lines)
    #expect(phone.chatTexts == ["session 1 2 1"])
  }

  @Test
  func tabsWithoutClaudeOpenInTheTerminalAndOfferNoChat() async {
    var snapshot = MacSnapshot.withClaude(in: [])
    snapshot.repositories[0].worktrees[0].tabs[1].agents = [.init(kind: "codex", activity: .busy)]
    let phone = PhoneWithMac()
    await phone.connect(answering: snapshot)
    for tab in [MacSnapshot.firstTab, MacSnapshot.secondTab] {
      await phone.send(.viewed(.tab(tab)))
      #expect(phone.state.face == .terminal)
      #expect(!phone.state.canSwitchFace)
      #expect(phone.mac.channels.map(\.session) == [MacSnapshot.session(tab)])
    }
    #expect(phone.mac.allChats.isEmpty)
  }

  @Test
  func aTabWhoseSessionDoesNotRunOffersToStartItInsteadOfAChat() async {
    let phone = PhoneWithMac()
    await phone.connect(answering: .withClaude(firstRuns: false))
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    #expect(phone.state.face == .terminal)
    #expect(phone.mac.allChats.isEmpty)
  }
}
