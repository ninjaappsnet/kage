import Foundation
import Testing

@testable import KageMobileKit

/// When the first message must not be typed, and what the app says then.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatStartRefusedTests {
  nonisolated static let ready = "Nothing was sent. Tap Send to send it."

  nonisolated static let reasons: [(DeviceClaudeStart, String?)] = [
    (DeviceClaudeStart(), nil),
    (DeviceClaudeStart(because: .shellBusy), "The shell in this tab is still busy, so Claude hasn't started there."),
    (DeviceClaudeStart(because: .notRunning), "Claude isn't running in this tab. The terminal shows why."),
    (
      DeviceClaudeStart(because: .asks, words: "trust this folder"),
      "Claude asks something first: trust this folder. Answer it in the terminal."
    ),
    (DeviceClaudeStart(because: .asks), "Claude asks something first. Answer it in the terminal."),
    (DeviceClaudeStart(because: .noStateFile), "Claude isn't ready yet. The terminal shows why."),
  ]

  @Test(.timeLimit(.minutes(1)), arguments: reasons)
  func aClaudeThatIsNotReadyInAMinuteGetsNothingAndTheAppSaysWhy(
    _ why: DeviceClaudeStart, _ words: String?
  ) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.frame(.starting(why))
    #expect(start.chat?.place == .starting(words))
    await start.passes(55)
    #expect(start.start?.isWaiting == true && start.notice == nil && start.chat?.place == .starting(words))
    await start.passes(5)
    #expect(
      start.notice == "Nothing was sent. " + (words ?? "Claude isn't ready yet. The terminal shows why."),
      "\(start.notice ?? "")")
    #expect(start.offersTerminal && start.draft == "hello" && start.said.isEmpty)
    #expect(start.waysToTheTerminal == 1)
    await start.isReady()
    await start.passes(30)
    #expect(start.said.isEmpty, "a Claude that is ready only now gets the message without a tap")
    #expect(start.draft == "hello" && start.chat?.place == .empty)
    #expect(start.notice == Self.ready && !start.offersTerminal, "\(start.notice ?? "")")
    await start.phone.send(.projects(.chatSend(.sendTapped(start.tab))))
    #expect(start.said == ["hello"] && start.asked.count == 1)
  }

  nonisolated static func said(_ reason: String?) -> String {
    "Nothing was sent. " + (reason ?? "Tap Send once Claude is ready.")
  }

  enum Why: CaseIterable, Hashable {
    case unknown, shellBusy, notRunning, asksThis, asks, noStateFile, asksInACard

    var start: DeviceClaudeStart {
      self == .asksInACard ? DeviceClaudeStart(because: .asks) : ChatStartRefusedTests.reasons[place].0
    }
    var reason: String? {
      switch self {
      case .asksInACard: nil
      case .unknown: "Claude isn't ready yet. The terminal shows why."
      default: ChatStartRefusedTests.reasons[place].1
      }
    }
    private var place: Int { Self.allCases.firstIndex(of: self) ?? 0 }
  }

  @Test(.timeLimit(.minutes(1)), arguments: Why.allCases, [false, true])
  func theBoxGivesTheReasonTheChatGivesNowHoweverItChanges(_ first: Why, _ wasReadyBefore: Bool) async throws {
    for second in Why.allCases {
      let start = try await ChatStartPhone.waiting()
      await start.isListed()
      await start.tells(first)
      await start.send(.patienceOver(start.place, tab: try #require(UUID(uuidString: start.tab.tab))))
      start.expectsOneReason(first)
      for why in [second, first, second] {
        await start.tells(why)
        start.expectsOneReason(why)
      }
      await start.isReady()
      #expect(start.notice == Self.ready && start.reasonsShown == [] && start.waysToTheTerminal == 0)
      #expect(start.said.isEmpty && start.draft == "hello" && start.phone.problems == [])
      guard wasReadyBefore else { continue }
      await start.tells(second)
      start.expectsOneReason(second)
      await start.isReady("later")
      #expect(start.notice == Self.ready && start.waysToTheTerminal == 0 && start.said.isEmpty)
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func theBoxGivesNoReasonWhileTheChatIsNotLive() async throws {
    let start = try await ChatStartPhone.waiting()
    await start.tells(.shellBusy)
    await start.send(.patienceOver(start.place, tab: try #require(UUID(uuidString: start.tab.tab))))
    await start.phone.after { start.mac.end() }
    #expect(start.above?.tellsOfStart == false && start.notice == Self.said(nil) && !start.offersTerminal)
  }

  nonisolated static let refusals: [DeviceSayObstacle] = [.waiting, .notRunning, .notReady]

  @Test(.timeLimit(.minutes(1)), arguments: refusals)
  func aRefusedTapGivesTheChatsReasonOnceTheChatSaysThatClaudeStarts(_ why: DeviceSayObstacle) async throws {
    for first in Why.allCases {
      let start = try await ChatStartPhone.waiting()
      await start.isListed()
      await start.isReady()
      await start.answerSaying(.notTyped(why))
      #expect(start.notice == why.notice.text && start.waysToTheTerminal == 1, "\(start.notice ?? "")")
      for next in [first, .shellBusy, .asksInACard, first] {
        await start.tells(next)
        start.expectsOneReason(next)
      }
      await start.isReady("later")
      #expect(start.notice == Self.ready && start.reasonsShown == [] && start.waysToTheTerminal == 0)
      #expect(start.said == ["hello"] && start.draft == "hello" && start.phone.problems == [])
    }
  }

  nonisolated static let absences: [Between] = [.theList, .anotherTab, .theTerminal]

  @Test(.timeLimit(.minutes(1)), arguments: absences)
  func aReadyClaudeIsNotSaidToBeUnreadyWhileTheMacHasSaidNothingYet(_ absence: Between) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    await start.tells(.shellBusy)
    await start.send(.patienceOver(start.place, tab: try #require(UUID(uuidString: start.tab.tab))))
    await start.isReady()
    #expect(start.notice == Self.ready)
    await start.happens(absence)
    await start.isUndone(absence)
    #expect(start.above?.tellsOfStart == true && !start.hasWordOfTheMac, "the Mac has answered already")
    #expect(start.notice == Self.said(nil) && !start.offersTerminal, "\(start.notice ?? "")")
    await start.isReady("later")
    #expect(start.notice == Self.ready && start.waysToTheTerminal == 0 && start.said.isEmpty)
    await start.happens(absence)
    await start.isUndone(absence)
    await start.tells(.unknown)
    start.expectsOneReason(.unknown)
  }

  @Test(.timeLimit(.minutes(1)), arguments: refusals, absences)
  func aRefusedTapKeepsItsNoticeWhileTheMacHasSaidNothingYet(
    _ why: DeviceSayObstacle, _ absence: Between
  ) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    await start.isReady()
    await start.answerSaying(.notTyped(why))
    await start.happens(absence)
    await start.isUndone(absence)
    #expect(start.above?.tellsOfStart == true && !start.hasWordOfTheMac, "the Mac has answered already")
    #expect(start.notice == why.notice.text && start.waysToTheTerminal == 1, "\(start.notice ?? "")")
    await start.isReady("later")
    #expect(start.notice == why.notice.text, "\(start.notice ?? "")")
    await start.happens(absence)
    await start.isUndone(absence)
    await start.tells(.shellBusy)
    start.expectsOneReason(.shellBusy)
    #expect(start.said == ["hello"] && start.draft == "hello" && start.phone.problems == [])
  }

  @Test(.timeLimit(.minutes(1)), arguments: refusals)
  func inAConversationThatHasBegunARefusedTapKeepsItsNotice(_ why: DeviceSayObstacle) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    await start.isReady()
    await start.answerSaying(.typedAndReturned)
    #expect(start.start == nil)
    await start.phone.send(.projects(.draftChanged(start.tab, "more")))
    await start.phone.send(.projects(.chatSend(.sendTapped(start.tab))))
    await start.answerSaying(.notTyped(why))
    #expect(start.said == ["hello", "more"] && start.notice == why.notice.text, "\(start.notice ?? "")")
    await start.tells(.shellBusy)
    #expect(start.notice == why.notice.text)
    await start.isReady("later")
    #expect(start.notice == why.notice.text)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [DeviceSayObstacle.anotherMessage, .tooLong, .toolsKeepComing])
  func aNoticeAboutSomethingElseStaysWhateverTheChatSays(_ obstacle: DeviceSayObstacle) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    await start.isReady()
    await start.answerSaying(.notTyped(obstacle))
    let notice = start.notice
    #expect(notice == obstacle.notice.text, "\(notice ?? "")")
    for why in [Why.shellBusy, .asks, .unknown] {
      await start.tells(why)
      #expect(start.notice == notice)
    }
    await start.isReady()
    #expect(start.notice == notice && start.said.count == 1)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func theTerminalOfTheTabIsOneTapAway(_ isListedBefore: Bool) async throws {
    let start = try await ChatStartPhone.waiting()
    if isListedBefore { await start.isListed() }
    await start.frame(.starting(DeviceClaudeStart(because: .asks, words: "trust this folder")))
    await start.phone.send(.projects(.macs(.element(id: start.tab.mac, action: .faceChosen(.terminal)))))
    if !isListedBefore { await start.isListed() }
    #expect(start.mac.channels.map(\.session) == [MacSnapshot.session(start.tab.tab)])
    #expect(start.start?.isWaiting == false && start.draft == "hello")
    #expect(start.typing.written.isEmpty && start.said.isEmpty, "a question of Claude's was answered")
  }

  @Test(.timeLimit(.minutes(1)))
  func aStartThatGoesOnIsNeverAConversationThatCannotBeRead() async throws {
    let start = try await ChatStartPhone.waiting()
    await start.frame(.starting(DeviceClaudeStart(because: .noStateFile)))
    await start.phone.after { start.mac.endChats(throwing: KageSSHError.closed) }
    await start.passes(10)
    #expect(start.mac.chats.count == 1 && start.mac.chats.last?.reportsStart == true)
    #expect(start.chat?.place == .starting(nil), "\(String(describing: start.chat?.place))")
    await start.isReady()
    #expect(start.said == ["hello"])
  }

  @Test(.timeLimit(.minutes(1)))
  func aChatOnScreenSaysThatItsClaudeStartsAgain() async throws {
    let start = try ChatStartPhone(in: TypingPhone.worktree)
    var snapshot = MacSnapshot.withClaude().starting(as: "work")
    await start.phone.arrive(studio: snapshot)
    let tab = ProjectsFeature.OpenTab(mac: start.place.mac, tab: MacSnapshot.firstTab)
    await start.open(tab)
    #expect(start.mac.chats.last?.reportsStart == true)
    await start.frame(.opened(ChatPages.talk(1).page(1...1)))
    #expect(start.chat?.status == nil)
    await start.phone.after { start.mac.endChats(throwing: KageSSHError.closed) }
    await start.phone.refresh(studio: snapshot)
    await start.frame(.starting(DeviceClaudeStart(because: .shellBusy)))
    #expect(start.chat?.place == .lines && start.chat?.lines.count == 1)
    #expect(
      start.chat?.status?.text.hasPrefix("Claude is starting…") == true, "\(String(describing: start.chat?.status))")
    snapshot = snapshot.starting(as: nil)
    await start.phone.refresh(studio: snapshot)
    await start.open(nil)
    await start.open(tab)
    #expect(start.mac.chats.last?.reportsStart == false, "an older Kage doesn't know the word")
  }

  enum Between: CaseIterable {
    case typingLocks, anotherTab, theList, theTerminal, aCover, leavingTheApp, anEdit
  }

  @Test(.timeLimit(.minutes(1)), arguments: Between.allCases)
  func whatComesBetweenEndsTheWaitForGood(_ between: Between) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    await start.happens(between)
    #expect(start.start?.isWaiting == false && start.said.isEmpty)
    await start.isUndone(between)
    #expect(start.notice != Self.ready, "it says so before Claude is ready")
    if start.mac.chats.isEmpty == false {
      await start.isReady()
      #expect(start.notice == Self.ready && !start.offersTerminal, "\(start.notice ?? "")")
    }
    await start.passes(10)
    #expect(start.said.isEmpty, "the message goes out behind the person's back")
    #expect(start.draft == (between == .anEdit ? "hello you" : "hello"))
    #expect(start.notice?.hasPrefix("Nothing was sent.") == true, "\(start.notice ?? "")")
    #expect(start.phone.problems == [])
  }

  @Test(.timeLimit(.minutes(1)))
  func theSheetTheMessageWasWrittenInIsNoCover() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("hello")
    await start.answer(.open)
    await start.isReady()
    #expect(start.said.isEmpty, "nobody has looked yet what is in front of the chat")
    await start.cover(true)
    #expect(start.said.isEmpty && start.start?.isWaiting == true)
    await start.cover(false)
    #expect(start.said == ["hello"])
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func aClaudeThatWasReadyBehindACoverIsNotSaidToBeUnready(_ locks: Bool) async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("hello")
    await start.answer(.open)
    await start.isListed()
    await start.cover(true)
    await start.isReady()
    #expect(start.start?.isWaiting == true && start.notice == nil)
    if locks { await start.phone.type(.lockTapped) } else { await start.passes(60) }
    #expect(start.start?.isWaiting == false && start.said.isEmpty && start.draft == "hello")
    #expect(start.notice == Self.ready && !start.offersTerminal, "\(start.notice ?? "")")
  }

  enum Begun: CaseIterable { case whileItWaits, afterTheMinute, afterItOpenedEmpty }

  @Test(.timeLimit(.minutes(1)), arguments: Begun.allCases)
  func aConversationSomebodyBeganAtTheMacGetsNothingAndTheNextOneGetsATabOfItsOwn(_ when: Begun) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    let first = start.tab
    if when != .whileItWaits {
      await start.frame(.starting(DeviceClaudeStart(because: .asks, words: "trust this folder")))
      await start.passes(60)
    }
    if when == .afterItOpenedEmpty { await start.isReady("new:1:2") }
    await start.frame(.opened(ChatPages(conversation: "new:1:2", rows: []).saying("from the Mac").page(1...1)))
    let reason = "Nothing was sent. This conversation has begun already. Tap Send to go on in it."
    #expect(start.notice == reason, "\(start.notice ?? "")")
    await start.passes(60)
    await start.send(.newTapped(start.place))
    #expect(start.isBoxOpen && start.content?.text.isEmpty == true, "it goes on in the tab somebody uses")
    await start.say("another")
    #expect(start.tabs.count == 2 && start.tabs.last != first.tab, "\(start.tabs)")
    #expect(start.said.isEmpty && start.state.drafts[first] == "hello")
    #expect(start.state.chatSend.notices[first]?.text == reason)
  }

  @Test(.timeLimit(.minutes(1)))
  func theReasonOfAMessageThePersonSentAfterTheWaitStaysWhenSomebodyWritesAtTheMac() async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    await start.passes(60)
    await start.isReady("new:1:2")
    await start.phone.send(.projects(.chatSend(.sendTapped(start.tab))))
    await start.acceptTyping()
    #expect(start.said == ["hello"])
    await start.answerSaying(.keysOnly(.waiting))
    let reason = try #require(start.notice)
    #expect(reason.contains("may stand in the prompt there") && start.draft == "hello", "\(reason)")
    await start.frame(.opened(ChatPages(conversation: "new:1:2", rows: []).saying("from the Mac").page(1...1)))
    #expect(start.notice == reason && start.draft == "hello", "\(start.notice ?? "")")
    #expect(start.start == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func waitingForClaudeIsNoUseOfTheApp() async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    let used = start.phone.typingState.lastUse
    start.phone.suspend(for: .seconds(30))
    await start.isReady()
    #expect(start.said == ["hello"] && start.phone.typingState.lastUse == used)
  }
}

extension ChatStartRefusedTests {
  @Test(.timeLimit(.minutes(1)), arguments: [Between.typingLocks, .anotherTab, .aCover, .theTerminal, .leavingTheApp])
  func aMessageThatWaitsForItsConnectionIsTakenBackByWhatComesBetween(_ between: Between) async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isListed()
    await start.reconnectsWithoutTyping()
    #expect(start.start?.isWaiting == true && start.typing.connection == nil)
    await start.isReady()
    #expect(start.start?.isWaiting == false && start.said.isEmpty)
    #expect(start.typing.connection?.stage == .opening && start.phone.typingState.waiting?.turn != nil)
    await start.happens(between)
    await start.isUndone(between)
    await start.acceptTyping()
    await start.passes(10)
    #expect(start.said.isEmpty && start.draft == "hello")
    #expect(start.notice != nil && start.state.chatSend.messages.isEmpty)
    #expect(start.phone.problems == [])
  }

  @Test(.timeLimit(.minutes(1)))
  func aTypingKeyThatCanNotSignEndsItWithoutAFaceIDOfItsOwn() async throws {
    let start = try await ChatStartPhone.waiting()
    await start.reconnectsWithoutTyping()
    await start.isReady()
    let asked = start.phone.biometrics.asked
    await start.phone.after { start.typing.refuse(KageSSHError.keyUnusable) }
    #expect(!start.phone.biometrics.isAsking && start.phone.biometrics.asked == asked, "a Face ID comes up by itself")
    #expect(start.said.isEmpty && start.draft == "hello" && start.notice != nil)
    #expect(start.phone.typingState.lock == .locked && start.phone.typingState.waiting == nil)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func anActionOfAnEarlierTurnIsNeverRun(_ isUnlockedAgain: Bool) async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    let turn = phone.typingState.turn
    await phone.type(.lockTapped)
    if isUnlockedAgain {
      await phone.show(.first)
      await phone.unlock()
    }
    let before = (phone.typing.endpoints.count, phone.biometrics.asked, phone.typingState.lastUse)
    let action = TypingAction(id: UUID(), mac: phone.studio.id, request: .say(session: "s"), turn: turn)
    await phone.type(.run(action))
    #expect(phone.answered.last?.action == action.id && phone.typingState.waiting == nil)
    #expect(phone.typing.endpoints.count == before.0 && phone.biometrics.asked == before.1)
    #expect(phone.typingState.lastUse == before.2 && phone.requests.isEmpty)
  }

  @Test(.timeLimit(.minutes(1)))
  func anActionWithoutATapNeitherWakesARestingMacNorCountsAsAUse() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let action = TypingAction(
      id: UUID(), mac: phone.studio.id, request: .say(session: "s"), turn: phone.typingState.turn)
    phone.suspend(for: .seconds(100))
    let used = phone.typingState.lastUse
    await phone.type(.run(action))
    #expect(phone.requests == [.say(session: "s")] && phone.typingState.lastUse == used)
    await phone.after { phone.typing.end() }
    #expect(phone.content.rest != nil)
    var next = action
    next.id = UUID()
    let endpoints = phone.typing.endpoints.count
    await phone.type(.run(next))
    #expect(phone.typing.endpoints.count == endpoints && phone.content.rest != nil, "it wakes typing by itself")
    guard case .failure(TypingActionProblem.notReached)? = phone.answered.last?.result else {
      Issue.record("\(phone.answered)")
      return
    }
  }
}

extension ChatStartRefusedTests {
  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      (KageSSHOutput.refused(.unknownFolder), "Kage has no such folder or Claude account any more."),
      (KageSSHOutput.refused(.unknownAction), "Update Kage on Studio to start a conversation from this device."),
      (KageSSHOutput.failed("Kage isn't running.", status: 69), "Kage isn't running."),
    ])
  func aRefusalSaysThatNothingWasSentAndKeepsTheText(_ output: KageSSHOutput, _ reason: String) async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("hello")
    await start.answer(.success(output))
    #expect(start.start?.notice?.text == "Nothing was sent. " + reason, "\(start.start?.notice?.text ?? "")")
    #expect(start.isBoxOpen && start.content?.text == "hello" && start.content?.maySend == true)
    #expect(start.content?.mayPickAccount == true, "nothing was opened, so nothing has an account yet")
    await start.tapSend()
    #expect(start.asked.count == 2)
  }

  enum NotKnown: CaseIterable { case aBrokenConnection, aFailure, anotherAnswer, aLock }

  @Test(.timeLimit(.minutes(1)), arguments: NotKnown.allCases)
  func anAnswerThatNeverCameLeavesATabThatMayBeOpenAndTheNextSendAsksForTheSame(_ why: NotKnown) async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("hello")
    switch why {
    case .aBrokenConnection: await start.phone.after { start.typing.end() }
    case .aFailure: await start.answer(.success(.failed("Kage didn't answer.", status: 1)))
    case .anotherAnswer: await start.answer(.success(KageSSHOutput(exitStatus: 0, output: Data("{}".utf8))))
    case .aLock:
      await start.phone.type(.lockTapped)
      await start.phone.after { start.typing.end() }
    }
    #expect(start.start?.notice?.text == "Nothing was sent. The tab may be open on Studio.")
    #expect(start.isBoxOpen && start.content?.text == "hello" && start.asked.count == 1)
    await start.isGone()
    await start.isGone()
    #expect(start.isBoxOpen && start.content?.text == "hello", "a snapshot without the tab proves nothing")
    await start.send(.sendTapped(start.place))
    if start.phone.biometrics.isAsking { await start.phone.after { start.phone.biometrics.succeed() } }
    if start.typing.connection == nil { await start.phone.waitForConnections(.seconds(1)) }
    await start.acceptTyping()
    #expect(start.tabs.count == 2 && Set(start.tabs).count == 1, "\(start.tabs)")
    await start.answer(.open)
    #expect(start.start?.isWaiting == true && start.draft == "hello")
  }

  @Test(.timeLimit(.minutes(1)))
  func aTabTheMacListsAfterAllShowsWithTheTextAndSendsNothingByItself() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("hello")
    await start.phone.after { start.typing.end() }
    await start.isListed()
    #expect(!start.isBoxOpen && start.isOnScreen && start.draft == "hello")
    #expect(start.notice?.hasPrefix("Nothing was sent.") == true)
    await start.cover(false)
    await start.isReady()
    #expect(start.said.isEmpty && start.notice == Self.ready, "\(start.notice ?? "")")
    await start.open(nil)
    await start.send(.newTapped(start.place))
    #expect(!start.isBoxOpen && start.isOnScreen && start.asked.count == 1, "an empty tab is left behind")
  }

  @Test(.timeLimit(.minutes(1)))
  func aTabThatWasClosedMeanwhileIsLetGo() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("hello")
    await start.phone.after { start.typing.end() }
    await start.phone.waitForConnections(.seconds(1))
    await start.tapSend()
    await start.answer(.closed)
    #expect(start.start?.notice?.text == "That tab was closed on Studio. Nothing was sent.")
    #expect(start.isBoxOpen && start.content?.text == "hello")
    await start.tapSend()
    #expect(start.tabs.count == 3 && Set(start.tabs).count == 2, "\(start.tabs)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aTabClosedAtTheMacWhileClaudeStartsGivesTheTextBack() async throws {
    let start = try await ChatStartPhone.waiting()
    await start.isGone()
    #expect(start.isOnScreen == false || start.start?.isWaiting == true)
    await start.isListed()
    await start.isGone()
    #expect(start.isBoxOpen && start.content?.text == "hello" && start.state.openTab == nil)
    #expect(start.start?.notice?.text == "That tab was closed on Studio. Nothing was sent.")
    #expect(start.draft.isEmpty && start.said.isEmpty)
    await start.tapSend()
    #expect(Set(start.tabs).count == 2)
  }

  @Test(.timeLimit(.minutes(1)))
  func closingTheBoxWhileTheMacOpensTheTabSendsNothingAndLosesNoText() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("hello")
    await start.send(.shownChanged(nil))
    #expect(start.start?.notice?.text == "Nothing was sent. The tab may be open on Studio.")
    await start.answer(.open)
    #expect(start.state.openTab == nil && start.draft == "hello" && start.said.isEmpty)
    await start.isReady()
    #expect(start.said.isEmpty)
    await start.send(.newTapped(start.place))
    #expect(!start.isBoxOpen && start.isOnScreen)
  }

  @Test(.timeLimit(.minutes(1)))
  func aFolderHasOneStartAtATime() async throws {
    let start = try await ChatStartPhone.arrived()
    await start.say("hello")
    await start.tapSend()
    await start.write("other words")
    #expect(start.asked.count == 1 && start.content?.text == "hello")
    await start.answer(.open)
    #expect(start.draft == "hello")
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageTheMacRefusedKeepsItsTabAndOneThatWasLostDoesNot() async throws {
    for isLost in [false, true] {
      let start = try await ChatStartPhone.waiting()
      await start.isListed()
      await start.isReady()
      if isLost {
        await start.phone.after { start.typing.end() }
      } else {
        await start.answerSaying(.notTyped(.waiting))
      }
      #expect(start.said == ["hello"] && start.draft == (isLost ? "" : "hello"))
      await start.send(.newTapped(start.place))
      #expect(start.isBoxOpen == isLost && start.isOnScreen, "lost: \(isLost)")
    }
  }
}

extension ChatStartPhone {
  /// The Mac has said since the chat was opened that its Claude is starting.
  var hasWordOfTheMac: Bool { state.macs[id: tab.mac]?.chat.start != nil }

  func tells(_ why: ChatStartRefusedTests.Why) async {
    let requests = why == .asksInACard ? [AnswerSamples.request(1, AnswerSamples.colour)] : []
    await phone.after { mac.list(ClaudeRequestList(requests: requests)) }
    if why != .asksInACard, state.chatAnswer.card != nil { await phone.send(.projects(.chatAnswer(.putAwayTapped))) }
    await frame(.starting(why.start))
    #expect(state.hasLiveCard(in: tab) == (why == .asksInACard))
  }

  /// Chat and box together name the reason once and have one way to the terminal, and beside a card neither.
  func expectsOneReason(_ why: ChatStartRefusedTests.Why, _ place: SourceLocation = #_sourceLocation) {
    let says = "\(why): \(notice ?? "no notice"), above \(String(describing: above))"
    #expect(notice == ChatStartRefusedTests.said(why.reason), "\(says)", sourceLocation: place)
    #expect(Set(reasonsShown) == Set([why.reason].compactMap(\.self)), "\(says)", sourceLocation: place)
    #expect(
      reasonsShown.count <= 1 && waysToTheTerminal == (why == .asksInACard ? 0 : 1), "\(says)", sourceLocation: place)
  }

  func happens(_ between: ChatStartRefusedTests.Between) async {
    switch between {
    case .typingLocks: await phone.type(.lockTapped)
    case .anotherTab: await open(ProjectsFeature.OpenTab(mac: tab.mac, tab: MacSnapshot.firstTab))
    case .theList: await open(nil)
    case .theTerminal: await phone.send(.projects(.macs(.element(id: tab.mac, action: .faceChosen(.terminal)))))
    case .aCover: await cover(true)
    case .leavingTheApp: await phone.send(.scenePhaseChanged(.background))
    case .anEdit: await phone.send(.projects(.draftChanged(tab, "hello you")))
    }
  }

  func isUndone(_ between: ChatStartRefusedTests.Between) async {
    switch between {
    case .typingLocks, .anEdit: break
    case .anotherTab, .theList: await open(tab)
    case .theTerminal: await phone.send(.projects(.macs(.element(id: tab.mac, action: .faceChosen(.chat)))))
    case .aCover: await cover(false)
    case .leavingTheApp:
      if typing.connection != nil { await phone.after { typing.end() } }
      for mac in [phone.studio, phone.mini] { await phone.after { phone.view(mac).end() } }
      await phone.send(.scenePhaseChanged(.active))
      await phone.after { phone.biometrics.succeed() }
      await phone.after { mac.accept() }
      await phone.after { mac.answer(.success(listing().answer)) }
      await phone.connectViews(to: [phone.mini])
    }
  }
}
