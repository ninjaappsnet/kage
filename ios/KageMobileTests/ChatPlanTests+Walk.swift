import Foundation
import Testing

@testable import KageMobileKit

/// The whole app with one chat, plans of Claude's that open and close on the Mac, and a person who writes about each,
/// leaves, comes back and taps.
@MainActor
private final class PlanningPhone: WalkedPhone {
  struct Bounds {
    var plans: Int
    var taps: Int
    /// The Mac also refuses the typing connection or drops it, somebody else answers first, and a menu covers the card.
    var hasEveryAnswer: Bool
  }

  struct World: Hashable {
    var isThere = false
    /// The plans open on the Mac, by number, and how many there were.
    var open: [Int] = []
    var opened = 0
    /// The app has the list as it is.
    var isListed = false
    /// The plans of the last list the app has of this chat.
    var listed: [Int]?
    var isAway = false
    var card = ""
    var taps: [String] = []
    var running = 0
    var link = ""
    var written: Set<Int> = []
    var toldSent: Set<Int> = []
    var putAway: Set<Int> = []
    /// The plans whose words the app has somewhere but in its taps.
    var held: Set<Int> = []
  }

  enum Event: Hashable {
    case arrives
    case planOpens
    case planCloses
    case listComes
    case writes
    case settles
    case isCovered
    case tapsSendBack
    case sendsAgain
    case macAccepts
    case macRefuses
    case answers(ClaudeAnswerReply)
    case drops
    case leaves
    case returns
    case tapsDone
  }

  private let bounds: Bounds
  private let phone: ChatAnswerPhone
  private(set) var world = World()

  init(_ bounds: Bounds) {
    self.bounds = bounds
    guard var chat = try? ChatSendPhone() else { fatalError("no phone") }
    (chat.listsCommands, chat.listsChanges, chat.tellsReasons, chat.listsPlans) = (true, true, true, true)
    phone = ChatAnswerPhone(chat: chat)
  }

  nonisolated deinit {}

  private static func words(_ plan: Int) -> String { "words about plan \(plan)." }

  private static func request(_ plan: Int) -> ClaudeRequest { PlanSamples.request(plan, "Plan \(plan)") }

  private func number(_ id: UUID) -> Int { (1...bounds.plans).first { Self.request($0).id == id } ?? 0 }

  private var shown: Int? { phone.card.map { number($0.request.id) } }

  var events: [Event] {
    guard world.isThere else { return [.arrives] }
    var events: [Event] = []
    if world.opened < bounds.plans { events.append(.planOpens) }
    if !world.open.isEmpty { events.append(.planCloses) }
    if world.isAway {
      events.append(.returns)
    } else {
      events.append(.leaves)
      if !world.isListed { events.append(.listComes) }
    }
    if let card = phone.card {
      if card.isLive {
        if phone.answers.mayChoose, card.refusalWords.isEmpty { events.append(.writes) }
        if !card.isSettled { events.append(.settles) } else if bounds.hasEveryAnswer { events.append(.isCovered) }
        if phone.answers.taps.count < bounds.taps { events.append(.tapsSendBack) }
        if phone.says == .unknown, phone.answers.taps.last?.tries == 1 { events.append(.sendsAgain) }
      } else {
        events.append(.tapsDone)
      }
    }
    if phone.typing.connection?.stage == .opening { events.append(.macAccepts) }
    if phone.typing.runsInFlight > 0 { events += [.answers(.sent), .answers(.closed)] }
    guard bounds.hasEveryAnswer else { return events }
    if phone.typing.connection?.stage == .opening { events.append(.macRefuses) }
    if phone.typing.runsInFlight > 0 { events += [.answers(.other), .drops] }
    return events
  }

  func take(_ event: Event) async -> String? {
    let (tapped, card) = (phone.answers.taps.count, phone.card)
    if await !happensOnTheMac(event) { await happensOnThePhone(event) }
    look()
    return broken(tappedBefore: tapped, cardBefore: card)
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
    case .listComes:
      await phone.list(world.open.map(Self.request))
      world.isListed = true
    case .macAccepts: await phone.chat.acceptTyping()
    case .macRefuses: await phone.phone.after { phone.typing.refuse(KageSSHError.unreachable) }
    case .answers(let reply):
      if reply == .sent, let answered = phone.answers.taps.last(where: { $0.says == .sending }) {
        world.toldSent.insert(number(answered.answer.request))
      }
      await phone.reply(reply)
    case .drops: await phone.phone.after { phone.typing.end() }
    default: return false
    }
    return true
  }

  private func happensOnThePhone(_ event: Event) async {
    switch event {
    case .writes:
      if let shown {
        await phone.write(Self.words(shown))
        world.written.insert(shown)
      }
    case .settles:
      await phone.settle()
      await phone.chat.report()
      await phone.chat.report(on: phone.phone.mini)
    case .isCovered: await phone.hide()
    case .tapsSendBack: await phone.send(.denyTapped)
    case .sendsAgain:
      if let tap = phone.answers.taps.last { await phone.send(.sendAgainTapped(tap.id)) }
    case .leaves:
      await phone.leaveForTheTerminal()
      (world.isAway, world.isListed) = (true, false)
    case .returns:
      await phone.returnToTheChat()
      world.isAway = false
    case .tapsDone:
      if let shown { world.putAway.insert(shown) }
      await phone.send(.putAwayTapped)
    default: fatalError("nobody does \(event)")
    }
  }

  private func look() {
    let answers = phone.answers
    world.card =
      phone.card.map { "\(number($0.request.id)) \($0.isLive) \($0.isSettled) \($0.view != nil) \($0.refusalWords)" }
      ?? ""
    world.taps = answers.taps.map { "\(number($0.answer.request)) \($0.says) \($0.tries)" }
    world.listed = answers.listed?.list.requests.map { number($0.id) }
    world.running = phone.typing.runsInFlight
    world.link = phone.typing.connection.map { "\($0.stage) \($0.isToldToClose)" } ?? ""
    var withoutTaps = answers
    withoutTaps.taps = []
    let held = "\(withoutTaps)"
    world.held = Set((1...bounds.plans).filter { held.contains(Self.words($0)) })
  }

  private func broken(tappedBefore: Int, cardBefore: ChatAnswerState.Card?) -> String? {
    for answer in phone.sent where answer.decision != .deny(words: Self.words(number(answer.request))) {
      return "\(answer) isn't the words written about its plan"
    }
    for tap in phone.answers.taps where tap.answer.decision != .deny(words: Self.words(number(tap.answer.request))) {
      return "a tap says \(tap.answer)"
    }
    if phone.answers.taps.count > tappedBefore, cardBefore?.isSettled != true || cardBefore?.isLive != true {
      return "a tap counted on a card that hadn't settled"
    }
    if let card = phone.card {
      let plan = number(card.request.id)
      if card.isLive, world.isListed, !world.open.contains(plan) { return "a closed plan's card is live" }
      if !card.refusalWords.isEmpty, card.refusalWords != Self.words(plan) { return "a card has another plan's words" }
      if world.written.contains(plan), card.refusalWords.isEmpty, !world.putAway.contains(plan) {
        return "the words about plan \(plan) are gone from its card"
      }
    } else if !world.isAway, world.isListed, !world.open.isEmpty {
      return "an open plan has no card"
    }
    for plan in world.written.subtracting(world.toldSent).subtracting(world.putAway) where !world.held.contains(plan) {
      return "the words about plan \(plan) are lost"
    }
    if world.isAway, let kept = world.held.first(where: world.toldSent.contains) {
      return "the words Claude has are kept for plan \(kept)"
    }
    for tap in phone.answers.taps where tap.says == .sent && !world.toldSent.contains(number(tap.answer.request)) {
      return "the app says sent and the Mac didn't"
    }
    return phone.phone.problems.first
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    guard world.isThere else { return (0, nil) }
    let before = phone.answers
    var late: [ChatAnswerAction] = [
      .allowTapped, .sendTapped, .cardSettled(time: 0), .sendAgainTapped(UUID()), .cardHidden(UUID(), view: UUID()),
      .listed(ChatAnswerAction.Listed(channel: 0, list: ClaudeRequestList(requests: [Self.request(1)]))),
      .channelEnded(channel: 0, isFinal: true),
    ]
    if phone.card?.isLive != false { late.append(.putAwayTapped) }
    if phone.card?.isLive != true || phone.card?.isSettled != true { late.append(.denyTapped) }
    for action in late {
      await phone.send(action)
      if phone.answers != before { return (late.count, "a late \(action) changes the app") }
    }
    return (late.count, nil)
  }
}

/// The whole app with one chat, plans of Claude's that open and close, and the Mac's snapshots, asked for and answered
/// in any order with that.
@MainActor
private final class WaitingPhone: WalkedPhone {
  struct World: Hashable {
    var isThere = false
    var open: Int?
    var opened = 0
    var isAway = false
    /// The app has shown a card of a plan that it hasn't heard the end of.
    var isFollowed = false
    var card = ""
    var saysWaiting = false
    /// The app may not say that Claude waits, because of a plan that closed.
    var isOut = false
    var isAsking = false
    /// The snapshot on its way was asked for after the latest plan closed.
    var isLater = false
  }

  enum Event: Hashable {
    case arrives
    case planOpens
    case planCloses
    case leaves
    case returns
    case tapsDone
    case asks
    case answers(isWaiting: Bool)
  }

  private static let plans = 2
  private let phone: ChatAnswerPhone
  private(set) var world = World()

  init() {
    guard var chat = try? ChatSendPhone() else { fatalError("no phone") }
    (chat.listsCommands, chat.listsChanges, chat.tellsReasons, chat.listsPlans) = (true, true, true, true)
    phone = ChatAnswerPhone(chat: chat)
  }

  nonisolated deinit {}

  var events: [Event] {
    guard world.isThere else { return [.arrives] }
    var events: [Event] = [world.isAway ? .returns : .leaves]
    if world.open != nil { events.append(.planCloses) } else if world.opened < Self.plans { events.append(.planOpens) }
    if phone.card?.isLive == false { events.append(.tapsDone) }
    return events + (world.isAsking ? [.answers(isWaiting: true), .answers(isWaiting: false)] : [.asks])
  }

  func take(_ event: Event) async -> String? {
    switch event {
    case .arrives:
      await phone.chat.arrive()
      world.isThere = true
    case .planOpens:
      world.opened += 1
      world.open = world.opened
      await list()
    case .planCloses:
      world.open = nil
      await list()
    case .leaves:
      await phone.leaveForTheTerminal()
      world.isAway = true
    case .returns:
      await phone.returnToTheChat()
      await phone.chat.chat(.opened(ChatPages.talk(2).page(1...2)))
      world.isAway = false
      await list()
    case .tapsDone:
      await phone.send(.putAwayTapped)
      world.isFollowed = phone.card?.isLive == true
    case .asks:
      await phone.studioIsAsked()
      (world.isAsking, world.isLater) = (true, world.isOut)
    case .answers(let isWaiting):
      await phone.chat.report(isWaiting ? .awaitingInput : .busy)
      (world.isAsking, world.saysWaiting) = (false, isWaiting)
      if world.isLater { world.isOut = false }
    }
    world.card = phone.card.map { "\($0.request.id) \($0.isLive)" } ?? ""
    return broken()
  }

  private func list() async {
    guard !world.isAway else { return }
    await phone.list(world.open.map { [PlanSamples.request($0)] } ?? [])
    if world.open == nil, world.isFollowed { (world.isOut, world.isLater) = (true, false) }
    world.isFollowed = phone.card?.isLive == true
  }

  private func broken() -> String? {
    guard world.isThere, !world.isAway else { return nil }
    if world.isAsking != (phone.studio.asksInFlight > 0) { return "the walk doesn't know what the app asked" }
    let isBesideALivePlan = phone.card?.isLive == true
    let expected: ChatContent.Status? =
      if !world.saysWaiting {
        phone.status?.isWorking == true ? phone.status : nil
      } else {
        world.isOut || isBesideALivePlan ? nil : .claudeWaits
      }
    if phone.status != expected {
      return "the chat says \(phone.status?.text ?? "nothing"), not \(expected?.text ?? "nothing")"
    }
    return phone.phone.problems.first
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    guard world.isThere else { return (0, nil) }
    let before = phone.answers
    await phone.send(.listed(ChatAnswerAction.Listed(channel: 0, list: ClaudeRequestList(requests: []))))
    return (1, phone.answers == before ? nil : "a list of an older channel changes the app")
  }
}

extension ChatPlanTests {
  @Test(.timeLimit(.minutes(10)))
  func noOrderOfSnapshotsAndClosingsSaysThatClaudeWaitsForAPlanThatClosed() async throws {
    let walk = EventWalk { WaitingPhone() }
    try await walk.explore()
    #expect(walk.worlds.contains { $0.saysWaiting && $0.isOut && $0.isAsking && !$0.isLater && $0.card.isEmpty })
    #expect(walk.worlds.contains { $0.saysWaiting && $0.isOut && $0.isLater })
    #expect(walk.worlds.contains { $0.saysWaiting && !$0.isOut && $0.opened == 2 && $0.open == nil })
  }

  @Test(.timeLimit(.minutes(10)), arguments: [true, false])
  func noOrderLosesWordsSendsThemForAnotherPlanOrOnAnUnsettledCard(_ hasEveryAnswer: Bool) async throws {
    let bounds =
      hasEveryAnswer
      ? PlanningPhone.Bounds(plans: 1, taps: 2, hasEveryAnswer: true)
      : PlanningPhone.Bounds(plans: 2, taps: 1, hasEveryAnswer: false)
    let walk = EventWalk { PlanningPhone(bounds) }
    try await walk.explore()
    for says in ["sending", "sent", "notSent"] + (hasEveryAnswer ? ["other", "unknown"] : []) {
      #expect(walk.worlds.contains { $0.taps.contains { $0.contains(" " + says) } }, "no tap was ever \(says)")
    }
    #expect(walk.worlds.contains { $0.isAway && !$0.held.isEmpty }, "no words were kept while away")
    #expect(walk.worlds.contains { $0.card.contains("false") && $0.card.contains("words") })
  }
}
