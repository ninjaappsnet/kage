import Foundation
import Testing

@testable import KageMobileKit

/// The whole app with one folder, a person who taps Send there again and again, a Kage that opens tabs early, late or
/// not at all, and Claudes that get ready whenever they like. The events are those of formal/ios-chat-start/Start.tla.
@MainActor
private final class StartingPhone: WalkedPhone {
  struct Bounds {
    var taps = 2
    var troubles = 2
  }

  enum Run: Hashable {
    /// A request for the tab, and what Kage has done with it.
    case tab(Int, DeviceClaudeTab.Phase?)
    case say(Int, tap: Int)
  }

  struct Tab: Hashable {
    var isOpen = false
    var wasOpened = false
    var isIdle = false
    /// A message was typed into it, or may have been.
    var isUsed = false
  }

  struct World: Hashable {
    var isThere = false
    var taps = 0
    var troubles = 0
    var tabs: [Tab] = []
    var runs: [Run] = []
    /// Requests whose connection is gone and which Kage may still carry out.
    var late: [Int] = []
    var listTaken: [Int]?
    /// What each tap asked for, and whether something came between since.
    var asked: [Int] = []
    var isDisturbed = false
    var said: [Int] = []
    var shown = ""
    var typing = ""
  }

  enum Event: Hashable {
    case arrives
    case newConversation
    case sends
    case sendsTheDraft
    case kageOpens(Int)
    case kageOpensLate
    case kageAnswers
    case kageRefuses
    case macAccepts
    case drops
    case claudeIsIdle
    case claudeTells(DeviceClaudeStart.Reason)
    case typed(DeviceSayOutcome.Name)
    case closedAtTheMac(Int)
    case listIsAskedFor
    case listArrives(isStale: Bool)
    case locks
    case isCovered
    case looksElsewhere
    case closesTheBox
    case patienceEnds
  }

  private let bounds: Bounds
  private let start: ChatStartPhone
  private(set) var world = World()
  private var ids: [String] = []
  private var requests = 0
  private var sayings = 0
  private var idleTurns: [Int: String] = [:]

  init(_ bounds: Bounds) {
    self.bounds = bounds
    guard let start = try? ChatStartPhone() else { fatalError("no phone") }
    self.start = start
  }

  nonisolated deinit {}

  private var phone: TypingPhone { start.phone }
  private var openOrdinal: Int? {
    guard let tab = start.state.openTab, tab.mac == phone.studio.id else { return nil }
    return ids.firstIndex(of: tab.tab)
  }
  private var isChatOpen: Bool { start.mac.chats.last.map { !$0.isOver } ?? false }
  private var hasChatOpened: Bool { start.state.macs[id: phone.studio.id]?.chat.channel?.hasOpened == true }
  private var openTabs: [Int] { world.tabs.indices.filter { world.tabs[$0].isOpen } }

  private var snapshot: MacSnapshot { listing(openTabs) }

  private func listing(_ tabs: [Int]) -> MacSnapshot {
    tabs.reduce(.thatStartsClaude()) {
      $0.listing(ids[$1], in: start.place.worktree, reporting: false, running: true)
    }
  }

  var events: [Event] {
    guard world.isThere else { return [.arrives] }
    var events: [Event] = []
    if world.taps < bounds.taps {
      if start.content?.maySend == true, start.isBoxOpen { events.append(.sends) }
      if let tab = start.state.openTab, openOrdinal != nil, start.state.canSendMessage(in: tab),
        start.state.drafts[tab] != nil
      {
        events.append(.sendsTheDraft)
      }
    }
    if !start.isBoxOpen { events.append(.newConversation) }
    if start.typing.connection?.stage == .opening { events.append(.macAccepts) }
    for (index, run) in world.runs.enumerated() {
      if case .tab(_, nil) = run { events.append(.kageOpens(index)) }
    }
    if !world.late.isEmpty { events.append(.kageOpensLate) }
    switch world.runs.first {
    case .tab(_, nil): events.append(.kageRefuses)
    case .tab: events.append(.kageAnswers)
    case .say: events += [.typed(.returned), .typed(.refused)]
    case nil: break
    }
    if let open = openOrdinal, isChatOpen, !hasChatOpened, world.tabs[open].isOpen, !world.tabs[open].isUsed {
      events.append(.claudeIsIdle)
      if start.start?.told != nil {
        events += [.shellBusy, .asks].filter { $0 != start.chatState?.start?.because }.map(Event.claudeTells)
      }
    }
    events += listEvents
    if world.troubles < bounds.troubles { events += troubles }
    return events
  }

  private var listEvents: [Event] {
    guard let taken = world.listTaken else { return [.listIsAskedFor] }
    return taken == openTabs
      ? [.listArrives(isStale: false)] : [.listArrives(isStale: false), .listArrives(isStale: true)]
  }

  private var troubles: [Event] {
    var events = openTabs.map(Event.closedAtTheMac)
    if start.typing.connection?.stage == .open { events.append(.drops) }
    if start.start?.isOpening == true { events += [.closesTheBox, .locks] }
    if start.start?.isWaiting == true { events += [.locks, .isCovered, .looksElsewhere, .patienceEnds] }
    if case .sending = start.start?.phase { events += [.locks, .isCovered, .looksElsewhere] }
    return events
  }

  func take(_ event: Event) async -> String? {
    if troubles.contains(event) { world.troubles += 1 }
    let before = world
    switch event {
    case .arrives:
      await phone.arrive(studio: .thatStartsClaude())
      await start.send(.newTapped(start.place))
      await start.write("hello")
      world.isThere = true
    case .newConversation: await start.send(.newTapped(start.place))
    case .sends:
      world.taps += 1
      world.isDisturbed = false
      await start.send(.sendTapped(start.place))
    case .sendsTheDraft:
      world.taps += 1
      world.isDisturbed = false
      if let tab = start.state.openTab { await phone.send(.projects(.chatSend(.sendTapped(tab)))) }
    case .macAccepts: await start.acceptTyping()
    case .kageOpens, .kageOpensLate, .kageAnswers, .kageRefuses, .typed, .claudeIsIdle, .claudeTells:
      await answer(event)
    case .listIsAskedFor, .listArrives: await lists(event)
    default: await trouble(event)
    }
    return sync(event, before) ?? broken(by: event, before)
  }

  private func answer(_ event: Event) async {
    switch event {
    case .kageOpens(let index):
      guard case .tab(let tab, _) = world.runs[index] else { return }
      world.runs[index] = .tab(tab, opens(tab))
    case .kageOpensLate: _ = opens(world.late.removeFirst())
    case .kageAnswers:
      guard case .tab(_, let phase?) = world.runs.removeFirst() else { return }
      await start.answer(phase)
      if start.start?.isWaiting == true { await start.send(.coverChanged(start.tab, false)) }
    case .kageRefuses:
      world.runs.removeFirst()
      await start.answer(.success(.refused(.unknownFolder)))
    case .typed(let name):
      guard case .say(let tab, _) = world.runs.removeFirst() else { return }
      if name == .returned { world.tabs[tab].isUsed = true }
      await start.answerSaying(name == .returned ? .typedAndReturned : .notTyped(.waiting))
    case .claudeIsIdle:
      if let open = openOrdinal {
        world.tabs[open].isIdle = true
        await start.isReady("talk \(open)")
      }
    case .claudeTells(let reason): await start.frame(.starting(DeviceClaudeStart(because: reason)))
    default: break
    }
  }

  /// Opens the tab unless there ever was one with its id.
  private func opens(_ tab: Int) -> DeviceClaudeTab.Phase {
    if !world.tabs[tab].wasOpened { (world.tabs[tab].wasOpened, world.tabs[tab].isOpen) = (true, true) }
    return world.tabs[tab].isOpen ? .open : .closed
  }

  private func lists(_ event: Event) async {
    if case .listArrives(let isStale) = event {
      let tabs = isStale ? world.listTaken ?? [] : openTabs
      world.listTaken = nil
      await phone.after { start.mac.answer(.success(listing(tabs).answer)) }
      return
    }
    for _ in 0..<3 where start.mac.asksInFlight == 0 {
      let generation = start.state.macs[id: phone.studio.id]?.generation ?? 0
      let beat = MacConnectionFeature.Action.beat(generation, hasHeard: true)
      await phone.send(.projects(.macs(.element(id: phone.studio.id, action: beat))))
    }
    world.listTaken = openTabs
  }

  private func trouble(_ event: Event) async {
    if case .closedAtTheMac(let tab) = event {
      world.tabs[tab].isOpen = false
      return
    }
    if event != .drops || start.start?.isOpening == true { world.isDisturbed = true }
    switch event {
    case .drops: await phone.after { start.typing.end() }
    case .locks:
      await phone.type(.lockTapped)
      await phone.after { start.typing.end() }
      await phone.giveTypingItsOwnFaceID()
    case .isCovered:
      await start.cover(true)
      await start.cover(false)
    case .looksElsewhere:
      let tab = start.state.openTab
      await start.open(nil)
      await start.open(tab)
      if let tab { await start.send(.coverChanged(tab, false)) }
    case .closesTheBox: await start.send(.shownChanged(nil))
    case .patienceEnds:
      if let tab = start.start?.tab { await start.send(.patienceOver(start.place, tab: tab)) }
    default: break
    }
  }

  /// Notes what the app sent, and what was lost with its connection.
  private func sync(_ event: Event, _ before: World) -> String? {
    if start.typing.runsInFlight == 0, !world.runs.isEmpty { loses() }
    let sent = Array(phone.requests.dropFirst(requests))
    requests = phone.requests.count
    for request in sent {
      switch request {
      case .startClaude(_, let id, _):
        if world.asked.count == world.taps { return "a tap asked for a tab twice" }
        let isNew = !ids.contains(id.uuidString)
        if isNew {
          if world.tabs.contains(where: { !$0.isUsed && ($0.isOpen || !$0.wasOpened) }) {
            return "a second tab though the one of an earlier tap is or may be there, empty"
          }
          ids.append(id.uuidString)
          world.tabs.append(Tab())
        }
        let tab = ids.firstIndex(of: id.uuidString) ?? 0
        world.asked += Array(repeating: -1, count: world.taps - world.asked.count - 1) + [tab]
        world.runs.append(.tab(tab, nil))
      case .say(let session):
        guard let tab = ids.firstIndex(where: { MacSnapshot.session($0) == session }) else {
          return "says it elsewhere"
        }
        if let problem = brokenSaying(in: tab, event) { return problem }
        world.said.append(world.taps)
        world.runs.append(.say(tab, tap: world.taps))
      default: return "sends \(request)"
      }
    }
    look()
    return nil
  }

  private func loses() {
    for run in world.runs {
      switch run {
      case .tab(let tab, nil): world.late.append(tab)
      case .tab: break
      case .say(let tab, _): world.tabs[tab].isUsed = true
      }
    }
    world.runs = []
  }

  private func brokenSaying(in tab: Int, _ event: Event) -> String? {
    if world.said.contains(world.taps) { return "one tap puts the message in twice" }
    if !world.tabs[tab].isIdle { return "types into a Claude that isn't ready" }
    if world.isDisturbed { return "types though something came between since the tap" }
    if world.tabs[tab].isUsed { return "types a first message into a conversation that has one" }
    if world.asked.count == world.taps, world.asked.last != tab, world.asked.last != -1 {
      return "types into another tab than the one this tap asked for"
    }
    return nil
  }

  private func look() {
    let state = start.state
    let tab = state.openTab
    let asked = state.macs[id: phone.studio.id]?.snapshotsAsked ?? 0
    let step = start.start.map {
      "\(Self.name($0.phase)) \($0.tab?.uuidString.suffix(2) ?? "-") \($0.notice?.text ?? "")"
    }
    world.shown = [
      step ?? "none",
      "known \(start.start?.knownAfterSnapshot.map { asked > $0 } as Any)",
      "asks \(start.start?.asks.count ?? 0)",
      "box \(start.isBoxOpen) \(start.content?.text ?? "")", "open \(openOrdinal ?? -1)",
      "draft \(tab.flatMap { state.drafts[$0] } ?? "")",
      "notice \(tab.flatMap { state.chatSend.notices[$0]?.text } ?? "")",
      "sent \(state.chatSend.messages.map { "\($0.phase)" })",
      "chat \(isChatOpen) \(hasChatOpened) \(start.chatState?.start?.because?.rawValue ?? "")",
      "listed \(state.macs[id: phone.studio.id]?.snapshot?.repositories.last?.worktrees.last?.tabs.count ?? 0)",
      "started \(ids.map { state.macs[id: phone.studio.id]?.startedChats[$0]?.wasListed as Any })",
      "drafts \(state.drafts.count)", "look \(state.chatStart.look?.isCovered == false)",
    ].joined(separator: ", ")
    let typing = phone.typingState
    world.typing =
      "\(typing.lock) \(typing.waiting != nil) \(typing.running.count) \(typing.resting.isEmpty) "
      + "\(start.typing.connection.map { "\($0.stage) \($0.isToldToClose)" } ?? "")"
  }

  private static func name(_ phase: ChatStartState.Start.Phase) -> String {
    switch phase {
    case .writing: "writing"
    case .opening: "opening"
    case .waiting(let wait): "waiting \(wait.wasOnScreen) \(wait.wasUncovered)"
    case .sending: "sending"
    case .resting: "resting"
    }
  }

  private func broken(by event: Event, _ before: World) -> String? {
    if let problem = phone.problems.first { return problem }
    let state = start.state
    let isTyped = world.tabs.contains(where: \.isUsed)
    let texts = [start.start?.text ?? ""] + state.drafts.values + state.chatSend.messages.map(\.text)
    let kept = texts.filter { $0.contains("hello") }
    if !isTyped, kept.isEmpty { return "the text is gone" }
    if kept.count > 1 { return "the text is there \(kept.count) times" }
    if world.isDisturbed, start.start?.isWaiting == true { return "it still waits though something came between" }
    if start.start?.isWaiting == true, openOrdinal == nil { return "it waits off screen" }
    if let open = openOrdinal, hasChatOpened, world.tabs[open].isIdle, !world.tabs[open].isUsed,
      let notice = start.notice, notice.contains("once Claude is ready") || notice.contains("isn't ready")
    {
      return "Claude is ready and the box says: \(notice)"
    }
    if start.isOnScreen, start.above?.tellsOfStart == true, let begun = start.start, let notice = start.notice,
      state.chatSend.notices[start.tab] == begun.told
        || start.hasWordOfTheMac && notice == DeviceSayObstacle.waiting.notice.text
    {
      let reason = start.above?.startReason
      if notice != ChatStartRefusedTests.said(reason) {
        return "the chat says \(reason ?? "nothing") and the box \(notice)"
      }
      if !start.hasWordOfTheMac, reason != nil { return "the Mac has said nothing and the box says: \(notice)" }
      if start.waysToTheTerminal != 1 { return "\(start.waysToTheTerminal) ways to the terminal" }
    }
    if event == .newConversation {
      let isEmptyTabKnown = start.state.openTab.map { state.chatStart.start(of: $0) != nil } ?? false
      if !start.isBoxOpen, !isEmptyTabKnown { return "New Conversation shows nothing" }
    }
    if case .listArrives(isStale: false) = event, let tab = start.start?.tab, start.start?.phase == .writing,
      openTabs.contains(where: { ids[$0] == tab.uuidString })
    {
      return "the Mac lists the tab and the app says that it may not be there"
    }
    return nil
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    guard world.isThere else { return (0, nil) }
    let before = start.state
    let old = ids.compactMap(UUID.init(uuidString:)).filter { $0 != start.start?.tab || start.start?.isWaiting != true }
    let late: [ProjectsFeature.Action] =
      (old + [UUID()]).map { .chatStart(.patienceOver(start.place, tab: $0)) }
      + [
        .typing(.delegate(.actionAnswered(UUID(), .failure(TypingActionProblem.interrupted)))),
        .typing(.delegate(.actionAnswered(UUID(), .success(KageSSHOutput(exitStatus: 0, output: Data()))))),
        .chatStart(.coverChanged(ProjectsFeature.OpenTab(mac: phone.mini.id, tab: "elsewhere"), false)),
      ]
    for action in late {
      await phone.send(.projects(action))
      if start.state != before { return (late.count, "a late \(action) changes the app") }
    }
    return (late.count, nil)
  }
}

extension DeviceSayOutcome {
  fileprivate enum Name: Hashable { case returned, refused }
}

extension ChatStartFlowTests {
  @Test(.timeLimit(.minutes(10)), arguments: [(taps: 2, troubles: 2), (taps: 3, troubles: 1)])
  func noOrderOpensASecondTabTypesUnaskedOrLosesTheText(_ taps: Int, _ troubles: Int) async throws {
    let walk = EventWalk { StartingPhone(StartingPhone.Bounds(taps: taps, troubles: troubles)) }
    try await walk.explore()
    #expect(walk.worlds.contains { $0.said.count == 1 && $0.taps == 1 }, "a calm start never arrives")
    #expect(
      walk.worlds.contains { $0.said == [2] && $0.tabs.count == 1 }, "no second tap ever used the first one's tab")
    #expect(walk.worlds.contains { $0.tabs.count == 2 }, "a closed tab is never let go")
    #expect(walk.worlds.contains { !$0.late.isEmpty }, "no request ever came late")
  }
}
