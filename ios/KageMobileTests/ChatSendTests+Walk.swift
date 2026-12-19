import Foundation
import Testing

@testable import KageMobileKit

/// The whole app with one chat, a person who sends the same words again and again, and a Mac that answers or not.
@MainActor
private final class SendingPhone: WalkedPhone {
  struct Bounds {
    var written: Int
    var said: Int
  }

  struct World: Hashable {
    var isThere = false
    var written = 0
    var said = 0
    var phases: [String] = []
    var box = 0
    var hasNotice = false
    var rows = 0
    /// Messages the Mac has typed that aren't in the conversation yet.
    var typed = 0
    /// Messages whose channel was lost, which the Mac may have typed or not.
    var lost = 0
    var link = ""
    var running = 0
    var isElsewhere = false
    /// Where the conversation ended when each message was sent, and the rows that were one already.
    var after: [Int64] = []
    var taken: Set<Int64> = []
  }

  enum Answer: Hashable {
    case typedAndReturned
    case notTyped
    case stands

    var outcome: DeviceSayOutcome {
      switch self {
      case .typedAndReturned: .typedAndReturned
      case .notTyped: .notTyped(.waiting)
      case .stands: .standsInPrompt(.waiting)
      }
    }
  }

  enum Event: Hashable {
    case arrives
    case writesAndSends
    case sendsTheBox
    case sendsAgain(Int)
    case macAccepts
    case macRefuses
    case answers(Answer)
    case drops
    case lostOneWasTyped
    case rowComes
    case patienceEnds
    case looksElsewhere
    case comesBack
    case locks
  }

  private static let words = "go on"
  private static let talk = ChatPages.talk(1)

  private let bounds: Bounds
  private let chat: ChatSendPhone
  private(set) var world = World()
  private var shown = 0
  private var seen = 0

  init(_ bounds: Bounds) {
    self.bounds = bounds
    guard let chat = try? ChatSendPhone() else { fatalError("no phone") }
    self.chat = chat
  }

  nonisolated deinit {}

  private var conversation: ChatPages {
    ChatPages(
      conversation: Self.talk.conversation,
      rows: Self.talk.rows + (0..<world.rows).map { _ in .user(text: Self.words, images: 0) })
  }

  var events: [Event] {
    guard world.isThere else { return [.arrives] }
    var events: [Event] = []
    if !world.isElsewhere {
      if world.written < bounds.written, world.box == 0 { events.append(.writesAndSends) }
      if world.said < bounds.said {
        if world.box > 0 { events.append(.sendsTheBox) }
        for (index, message) in chat.messages.enumerated() where message.phase.isOver {
          events.append(.sendsAgain(index))
        }
      }
    }
    if chat.typing.connection?.stage == .opening { events += [.macAccepts, .macRefuses] }
    if chat.typing.connection?.stage == .open { events.append(.drops) }
    if world.running > 0 {
      events += [.answers(.typedAndReturned), .answers(.notTyped), .answers(.stands)]
    }
    if world.lost > 0 { events.append(.lostOneWasTyped) }
    if world.typed > 0 { events.append(.rowComes) }
    if chat.messages.contains(where: { $0.phase == .returned }) { events.append(.patienceEnds) }
    events.append(world.isElsewhere ? .comesBack : .looksElsewhere)
    if world.running > 0 { events.append(.locks) }
    return events
  }

  func take(_ event: Event) async -> String? {
    let running = world.running
    switch event {
    case .arrives:
      await chat.arrive(showing: Self.talk.page(1...1))
      world.isThere = true
    case .writesAndSends:
      world.written += 1
      await chat.write(Self.words)
      await chat.tapSend()
    case .sendsTheBox:
      await chat.write(Self.words)
      world.written -= world.box - 1
      await chat.tapSend()
    case .sendsAgain(let index): await chat.send(.sendAgainTapped(chat.messages[index].id))
    case .macAccepts: await chat.acceptTyping()
    case .macRefuses: await chat.phone.after { chat.typing.refuse(KageSSHError.unreachable) }
    case .answers(let answer):
      if answer == .typedAndReturned { world.typed += 1 }
      await chat.answer(answer.outcome)
    case .drops:
      world.lost += running
      await chat.phone.after { chat.typing.end() }
    case .lostOneWasTyped:
      world.lost -= 1
      world.typed += 1
    case .rowComes: await rowComes()
    case .patienceEnds:
      for message in chat.messages where message.phase == .returned { await chat.send(.patienceOver(message.id)) }
    case .looksElsewhere, .comesBack: await goes(elsewhere: event == .looksElsewhere)
    case .locks:
      world.lost += running
      await leaveAndReturn()
    }
    look()
    return broken(by: event)
  }

  private func rowComes() async {
    world.typed -= 1
    world.rows += 1
    let last = conversation.rows.count
    if !world.isElsewhere { await chat.chat(.added(conversation.page(last...last))) }
  }

  private func goes(elsewhere: Bool) async {
    let other = ProjectsFeature.OpenTab(mac: chat.tab.mac, tab: MacSnapshot.secondTab)
    if elsewhere {
      await chat.open(other, showing: ChatPages.talk(1, conversation: "second").page(1...1))
    } else {
      await chat.open(chat.tab, showing: conversation.page(1...conversation.rows.count))
    }
    world.isElsewhere = elsewhere
  }

  private func leaveAndReturn() async {
    await chat.phone.send(.scenePhaseChanged(.background))
    await chat.phone.after { chat.typing.end() }
    for mac in [chat.phone.studio, chat.phone.mini] { await chat.phone.after { chat.phone.view(mac).end() } }
    await chat.phone.send(.scenePhaseChanged(.active))
    await chat.phone.after { chat.phone.biometrics.succeed() }
    await chat.connectViews()
    if !world.isElsewhere { await chat.chat(.opened(conversation.page(1...conversation.rows.count))) }
  }

  private func look() {
    world.said = chat.said.count
    world.phases = chat.messages.map { "\($0.phase)" }
    world.box = chat.box.isEmpty ? 0 : chat.box.split(separator: "\n").count
    world.hasNotice = chat.notice != nil
    world.link = chat.typing.connection.map { "\($0.stage) \($0.isToldToClose)" } ?? ""
    world.running = chat.typing.runsInFlight
    world.after = chat.messages.map(\.after)
    world.taken = chat.state.chatSend.taken[chat.tab]?.rows ?? []
  }

  private func broken(by event: Event) -> String? {
    let ids = chat.typing.said.map(\.message.id)
    if Set(ids).count != ids.count { return "a message went out twice for one tap" }
    let shownBefore = shown
    shown = world.written - world.box - chat.messages.count
    if shown < shownBefore { return "a text that was shown is back" }
    if shown > world.rows { return "a text is gone that the conversation doesn't show" }
    let free = (0..<world.rows).map { Int64(Self.talk.rows.count + $0) * ChatPages.rowLength }
      .filter { !world.taken.contains($0) }
    if !world.isElsewhere, let row = free.last, world.after.contains(where: { $0 <= row }) {
      return "a message stands under the chat though its row shows"
    }
    let typing = chat.state.typing
    let onItsWay = typing.waiting?.message != nil || typing.running.contains { $0.message != nil }
    let isSending = chat.state.chatSend.isSending(in: chat.tab)
    if isSending, !onItsWay { return "a message shows as sending though nothing is on its way" }
    if case .sendsAgain = event, !isSending { return "sending again sends nothing" }
    if chat.notice != nil, world.box == 0 { return "a reason stands over an empty box" }
    return chat.phone.problems.first
  }

  func takeLate() async -> (actions: Int, problem: String?) {
    guard world.isThere else { return (0, nil) }
    let before = chat.state
    let gone = chat.typing.said.map(\.message.id).filter { id in !chat.messages.contains { $0.id == id } }
    let late = (gone + [UUID()]).flatMap { id -> [ProjectsFeature.Action] in
      [
        .chatSend(.patienceOver(id)), .chatSend(.sendAgainTapped(id)), .chatSend(.removeTapped(id)),
        .typing(.delegate(.actionAnswered(id, .failure(TypingActionProblem.interrupted)))),
        .typing(.delegate(.actionAnswered(id, .failure(TypingActionProblem.notConfirmed)))),
      ]
    }
    for action in late {
      await chat.phone.send(.projects(action))
      if chat.state != before { return (late.count, "a late \(action) changes the app") }
    }
    return (late.count, nil)
  }
}

extension ChatSendTests {
  @Test(.timeLimit(.minutes(10)), arguments: [(written: 1, said: 3), (written: 2, said: 2)])
  func noOrderLosesATextSendsOneTwiceOrShowsOneThatIsNotThere(_ written: Int, _ said: Int) async throws {
    let walk = EventWalk { SendingPhone(SendingPhone.Bounds(written: written, said: said)) }
    try await walk.explore()
    let phases = Set(walk.worlds.flatMap(\.phases))
    for phase in ["sending", "returned", "unknown", "stands"] {
      #expect(phases.contains { $0.hasPrefix(phase) }, "no message was ever \(phase)")
    }
    #expect(walk.worlds.contains { $0.rows == written && $0.phases.isEmpty && $0.box == 0 })
  }
}
