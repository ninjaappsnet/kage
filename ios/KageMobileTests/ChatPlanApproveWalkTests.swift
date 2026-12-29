import Foundation
import Testing

@testable import KageMobileKit

/// The whole app with one chat, plans of Claude's that can be approved, a Mac whose choice changes, and a person who
/// reads, approves, writes, taps again, locks typing and leaves.
@MainActor
private final class ApprovingPhone: WalkedPhone {
  struct Bounds {
    var plans = 1
    var taps = 1
    var changes = 1
    var choices = Choice.allCases
    /// Every reply of the Mac, and a connection that ends in between.
    var hasEveryAnswer = false
    /// The card or its button alone leaves the screen, and typing locks.
    var hasCovers = false
    var hasWords = false
    var leaves = false
  }

  struct World: Hashable {
    var isThere = false
    var open: [Int] = []
    var opened = 0
    /// What the Mac says now about approving a plan, and how often that changed.
    var choice = Choice.auto
    var changes = 0
    var isListed = false
    /// The requests of the last list the app heard, which can be older than what the Mac holds.
    var heard: [String] = []
    var isAway = false
    var isLocked = false
    var card = ""
    var taps: [String] = []
    var running = 0
    var link = ""
    var toldSent: Set<Int> = []
    var sent = 0
    /// The plans whose words the app keeps while their chat isn't on screen.
    var kept: [Int] = []
  }

  enum Choice: Hashable, CaseIterable {
    case auto
    case alwaysAsks
    case untried

    var approval: ClaudePlanApproval {
      switch self {
      case .auto: .offered(.auto)
      case .alwaysAsks: .offered(.alwaysAsks)
      case .untried: .untried(version: "2.1.360")
      }
    }
  }

  enum Event: Hashable {
    case arrives
    case planOpens
    case planCloses
    case macChooses(Choice)
    case listComes
    case readsToTheEnd
    case isCovered
    case buttonLeaves
    case writes
    case clears
    case approves
    case sendsBack
    case sendsAgain
    case macAccepts
    case answers(ClaudeAnswerReply)
    case drops
    case locks
    case showsTheFace
    case leaves
    case returns
    case tapsDone
  }

  private static let words = "Leave the second step out."

  private let bounds: Bounds
  private let phone: ChatAnswerPhone
  private(set) var world = World()

  init(_ bounds: Bounds) {
    self.bounds = bounds
    guard var chat = try? ChatSendPhone() else { fatalError("no phone") }
    (chat.listsCommands, chat.listsChanges, chat.tellsReasons) = (true, true, true)
    (chat.listsPlans, chat.listsApprovals) = (true, true)
    phone = ChatAnswerPhone(chat: chat)
  }

  nonisolated deinit {}

  private func request(_ plan: Int) -> ClaudeRequest {
    PlanSamples.request(plan, "Plan \(plan)", approval: world.choice.approval)
  }

  private func number(_ id: UUID) -> Int {
    (1...bounds.plans).first { PlanSamples.request($0).id == id } ?? 0
  }

  private var mode: ClaudeModeAfterPlan? { phone.card?.request.plan?.approval?.mode }

  private var isAskedForAFace: Bool { phone.phone.biometrics.isAsking }

  var events: [Event] {
    guard world.isThere else { return [.arrives] }
    return onTheMac + (isAskedForAFace ? [.showsTheFace] : onThePhone)
  }

  private var onTheMac: [Event] {
    var events: [Event] = []
    if world.opened < bounds.plans { events.append(.planOpens) }
    if !world.open.isEmpty { events.append(.planCloses) }
    if world.changes < bounds.changes, !world.open.isEmpty {
      events += bounds.choices.filter { $0 != world.choice }.map(Event.macChooses)
    }
    if !world.isAway, !world.isListed { events.append(.listComes) }
    if phone.typing.connection?.stage == .opening { events.append(.macAccepts) }
    guard phone.typing.runsInFlight > 0 else { return events }
    events += [.answers(.sent), .answers(.otherMode)]
    if bounds.hasEveryAnswer {
      events += [.answers(.refused), .answers(.changed), .answers(.other), .drops]
    }
    return events
  }

  private var onThePhone: [Event] {
    var events: [Event] = []
    if bounds.leaves { events.append(world.isAway ? .returns : .leaves) }
    guard let card = phone.card else { return events }
    guard card.isLive else { return events + [.tapsDone] }
    if !card.isSettled || !card.isButtonSettled { events.append(.readsToTheEnd) }
    if bounds.hasCovers {
      if card.view != nil { events.append(.isCovered) }
      if card.button != nil { events.append(.buttonLeaves) }
      if !world.isLocked { events.append(.locks) }
    }
    if bounds.hasWords, phone.answers.mayChoose { events.append(card.refusalWords.isEmpty ? .writes : .clears) }
    if phone.answers.taps.count < bounds.taps {
      if mode != nil { events.append(.approves) }
      if !card.refusalWords.isEmpty { events.append(.sendsBack) }
    }
    if phone.says == .unknown, phone.answers.taps.last?.tries == 1 { events.append(.sendsAgain) }
    return events
  }

  func take(_ event: Event) async -> String? {
    let (before, card, sent) = (phone.answers.taps, phone.card, phone.sent.count)
    if await !happensOnTheMac(event) { await happensOnThePhone(event) }
    look()
    return broken(after: event, tapsBefore: before, cardBefore: card, sentBefore: sent)
  }

  private func happensOnTheMac(_ event: Event) async -> Bool {
    switch event {
    case .arrives:
      await phone.chat.arrive()
      world.isThere = true
    case .planOpens:
      world.opened += 1
      world.open.append(world.opened)
      world.isListed = false
    case .planCloses:
      world.open.removeFirst()
      world.isListed = false
    case .macChooses(let choice):
      (world.choice, world.changes, world.isListed) = (choice, world.changes + 1, false)
    case .listComes:
      await phone.list(world.open.map(request))
      world.isListed = true
    case .macAccepts: await phone.chat.acceptTyping()
    case .answers(let reply):
      if reply == .sent, let tap = phone.answers.taps.last(where: { $0.says == .sending }) {
        world.toldSent.insert(phone.answers.taps.firstIndex(of: tap) ?? -1)
      }
      await phone.reply(reply)
    case .drops: await phone.phone.after { phone.typing.end() }
    default: return false
    }
    return true
  }

  private func happensOnThePhone(_ event: Event) async {
    switch event {
    case .readsToTheEnd:
      await phone.settleWhole()
      await phone.chat.report()
      await phone.chat.report(on: phone.phone.mini)
    case .isCovered: await phone.hide()
    case .buttonLeaves: await phone.hideButton()
    case .writes: await phone.write(Self.words)
    case .clears: await phone.write("")
    case .approves: if let mode { await phone.send(.approveTapped(.init(mode: mode))) }
    case .sendsBack: await phone.send(.denyTapped)
    case .sendsAgain: if let tap = phone.answers.taps.last { await phone.send(.sendAgainTapped(tap.id)) }
    case .locks:
      await phone.phone.type(.lockTapped)
      world.isLocked = true
    case .showsTheFace: await phone.phone.after { phone.phone.biometrics.succeed() }
    case .tapsDone: await phone.send(.putAwayTapped)
    default: await turnsToOrFromTheChat(event)
    }
  }

  private func turnsToOrFromTheChat(_ event: Event) async {
    switch event {
    case .leaves:
      await phone.leaveForTheTerminal()
      (world.isAway, world.isListed) = (true, false)
    case .returns:
      await phone.returnToTheChat()
      world.isAway = false
    default: fatalError("nobody does \(event)")
    }
  }

  private func look() {
    world.card =
      phone.card.map { card in
        "\(number(card.request.id)) live \(card.isLive) \(String(describing: card.request.plan?.approval)) "
          + "changed \(card.modeWasChanged) card \(card.view != nil) \(card.isSettled) "
          + "button \(card.button != nil) \(card.isButtonSettled) words \(!card.refusalWords.isEmpty)"
      } ?? ""
    world.taps = phone.answers.taps.map { tap in
      "\(number(tap.answer.request)) \(tap.answer.mode.map(\.rawValue) ?? "words") \(tap.says) \(tap.tries)"
    }
    world.running = phone.typing.runsInFlight
    world.link = phone.typing.connection.map { "\($0.stage) \($0.isToldToClose)" } ?? ""
    world.link += isAskedForAFace ? " asks" : ""
    world.sent = phone.sent.count
    world.heard = (phone.answers.listed?.list.requests ?? []).map { request in
      "\(number(request.id)) \(String(describing: request.plan?.approval))"
    }
    world.kept = phone.answers.kept.map { number($0.request.id) }
  }

  private func broken(
    after event: Event, tapsBefore: [ChatAnswerState.Tap], cardBefore: ChatAnswerState.Card?, sentBefore: Int
  ) -> String? {
    let taps = phone.answers.taps
    if taps.count > tapsBefore.count {
      guard let tap = taps.last, let card = cardBefore else { return "a tap without a card" }
      if let problem = brokenBy(tap, on: card, after: event) { return problem }
    }
    for answer in phone.sent {
      guard let tap = taps.first(where: { $0.id == answer.tap }) else { return "\(answer) belongs to no tap" }
      if tap.answer != answer { return "\(answer) went out for \(tap.answer)" }
      if answer.decision == .allow, answer.mode == nil { return "an allowance without a mode went out" }
      if phone.sent.count(where: { $0.tap == answer.tap }) > tap.tries {
        return "\(answer) went out more than once a tap"
      }
    }
    for (index, tap) in taps.enumerated() where tap.says == .sent && !world.toldSent.contains(index) {
      return "the app says sent and the Mac didn't"
    }
    let counting = Dictionary(grouping: taps.filter { !$0.says.allowsAnotherTap }, by: \.answer.request)
    if counting.values.contains(where: { $0.count > 1 }) { return "two answers to one plan may count" }
    if event == .sendsAgain, phone.sent.count > sentBefore, cardBefore?.isButtonSettled != true,
      taps.last?.isAnApproval == true
    {
      return "an approval went again from a button that hadn't settled"
    }
    if event == .listComes, let card = phone.card, let cardBefore, card.request.id == cardBefore.request.id,
      card.request.plan?.approval != cardBefore.request.plan?.approval, card.isSettled || card.isButtonSettled
    {
      return "the times went on through another choice"
    }
    if world.isListed, let card = phone.card, card.isLive, card.request.plan?.approval != world.choice.approval {
      return "the card names another choice than the Mac's"
    }
    return phone.phone.problems.first
  }

  private func brokenBy(
    _ tap: ChatAnswerState.Tap, on card: ChatAnswerState.Card, after event: Event
  ) -> String? {
    if tap.answer.request != card.request.id || !card.isLive || !card.isSettled {
      return "a tap counted on another card, a closed one or one that hadn't settled"
    }
    guard tap.isAnApproval else { return event == .sendsBack ? nil : "\(event) sent words" }
    if event != .approves { return "\(event) approved" }
    if tap.answer.mode != card.request.plan?.approval?.mode { return "approved with a mode the card didn't name" }
    if !card.isButtonSettled { return "approved from a button that hadn't settled" }
    if !card.refusalWords.isEmpty { return "approved beside words" }
    return nil
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    guard world.isThere else { return (0, nil) }
    let before = phone.answers
    let olderList = ClaudeRequestList(requests: [PlanSamples.approvable(.changesFiles)])
    var late: [ChatAnswerAction] = [
      .allowTapped, .sendTapped, .cardSettled(time: 0), .buttonSettled(time: 0), .sendAgainTapped(UUID()),
      .listed(ChatAnswerAction.Listed(channel: 0, list: olderList)),
    ]
    let isReady =
      phone.card.map { card in
        card.isLive && card.isSettled && card.isButtonSettled && card.refusalWords.isEmpty && phone.answers.mayChoose
      } == true
    late += ClaudeModeAfterPlan.allCases.filter { !isReady || $0 != mode }.map { .approveTapped(.init(mode: $0)) }
    let hasSettled = phone.card?.isButtonSettled == true
    if let tap = phone.answers.taps.last, tap.isAnApproval, !hasSettled || tap.says != .unknown {
      late.append(.sendAgainTapped(tap.id))
    }
    for action in late {
      await phone.send(action)
      if phone.answers != before { return (late.count, "a late \(action) changes the app") }
    }
    return (late.count, nil)
  }
}

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatPlanApproveWalkTests {
  private static func walk(_ bounds: ApprovingPhone.Bounds) async throws -> [ApprovingPhone.World] {
    let walk = EventWalk { ApprovingPhone(bounds) }
    try await walk.explore()
    return walk.worlds
  }

  @Test(.timeLimit(.minutes(10)))
  func everyReplyWhileTheChoiceChanges() async throws {
    let worlds = try await Self.walk(.init(hasEveryAnswer: true))
    for says in ["sending", "sent", "notSent", "other", "otherMode", "changed", "unknown"] {
      #expect(worlds.contains { $0.taps.contains { $0.contains(" auto \(says)") } }, "no approval was \(says)")
    }
    #expect(worlds.contains { $0.taps.last?.hasSuffix(" 2") == true && $0.choice != .auto }, "never again")
    #expect(worlds.contains { $0.choice == .untried && $0.isListed && $0.card.contains("live true") })
  }

  @Test(.timeLimit(.minutes(10)))
  func aSecondTapAfterTheChoiceChanged() async throws {
    let worlds = try await Self.walk(.init(taps: 2, choices: [.auto, .alwaysAsks]))
    #expect(worlds.contains { $0.taps.count == 2 && $0.taps[1].contains("default sent") }, "never the new mode")
  }

  @Test(.timeLimit(.minutes(10)))
  func aChoiceThatChangesAndChangesBack() async throws {
    let worlds = try await Self.walk(.init(changes: 2, choices: [.auto, .alwaysAsks]))
    #expect(worlds.contains { $0.choice == .auto && $0.changes == 2 && $0.card.contains("changed true") })
  }

  @Test(.timeLimit(.minutes(10)))
  func thingsCoverTheCardAndTypingLocks() async throws {
    let worlds = try await Self.walk(.init(choices: [.auto, .alwaysAsks], hasCovers: true))
    #expect(worlds.contains { $0.link.contains("asks") && $0.choice != .auto && $0.isListed }, "no tap waited")
    #expect(worlds.contains { $0.isLocked && $0.sent == 1 })
  }

  @Test(.timeLimit(.minutes(10)))
  func plansFollowEachOtherWhileTheChatIsLeft() async throws {
    let worlds = try await Self.walk(.init(plans: 2, changes: 0, leaves: true))
    #expect(worlds.contains { $0.taps.contains { $0.hasPrefix("1 auto") } && $0.card.hasPrefix("2 live true") })
    #expect(worlds.contains { $0.isAway && $0.running > 0 }, "never left while an approval was on its way")
  }

  @Test(.timeLimit(.minutes(10)))
  func wordsBesideAnApprovalWhileTheChatIsLeft() async throws {
    let worlds = try await Self.walk(.init(taps: 2, changes: 0, hasWords: true, leaves: true))
    #expect(worlds.contains { $0.taps.contains { $0.contains("words") } }, "no plan went back")
    #expect(worlds.contains { $0.taps.contains { $0.contains(" auto ") } && $0.card.contains("words true") })
    #expect(worlds.contains { !$0.kept.isEmpty }, "no words were kept")
  }
}
