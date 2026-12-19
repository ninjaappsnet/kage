import Foundation
import Synchronization

@testable import KageMobileKit

/// The real chat reducer against the Mac of formal/ios-chat/Chat.tla: a value, so that a search can go on from it in
/// every direction. Rows are written whole here; that the gate sends no half row is the Mac's side of the model. A
/// channel the app has left sends nothing new: the app can't tell that from what was on its way already.
struct ChatWalk {
  struct Bounds {
    var tabs: Int
    var conversations: Int
    var rows: Int
    var channels: Int
    var asks: Int
    var framesOnTheWay: Int
  }

  enum Event: Hashable {
    case rowWritten(Int)
    case newConversation(Int)
    case resumed(Int, Int)
    case gateOpens(Int, from: Int)
    case gateAdds(Int)
    case gateAnswers(Int, from: Int)
    case arrives(Int)
    case viewed(Int)
    case drops
    case reconnects
    case asksForOlder
  }

  enum Landmark: CaseIterable {
    case lateFrameDropped
    case joinedAfterADrop
    case replacedAfterAGap
    case olderAdded
    case olderIgnored
    case olderEmpty
    case waitEndedByAnotherConversation
    case resumed
  }

  struct Page: Hashable {
    enum Kind { case opened, added, older }

    var kind: Kind
    var conversation: Int
    var from: Int
    var upTo: Int
  }

  struct Ask: Hashable {
    var conversation: Int
    var before: Int
  }

  struct Served: Hashable {
    var tab: Int
    var isOpen = true
    var conversation = 0
    var sent = 0
    var pages: [Page] = []
    var asks: [Ask] = []
  }

  struct Shown: Hashable {
    var conversation: Int
    var from: Int
    var upTo: Int
  }

  struct World: Hashable {
    var rows: [Int]
    var owners: [Int]
    var current: [Int]
    var served: [Served] = []
    var viewed = 0
    var isConnected = true
    var asked = 0
    var channel: Int?
    var hasOpened = false
    var isAsking = false
    var shown: Shown?
  }

  private final class Questions: Sendable {
    let asked = Mutex<[DeviceChatAsk]>([])
  }

  private let bounds: Bounds
  private let questions = Questions()
  private let link: MacLink
  private var app = ChatFeature.State()
  private(set) var world: World
  private(set) var landmarks: Set<Landmark> = []

  init(_ bounds: Bounds) {
    self.bounds = bounds
    let conversations = 1...bounds.conversations
    world = World(
      rows: conversations.map { _ in 0 }, owners: conversations.map { $0 <= bounds.tabs ? $0 : 0 },
      current: Array(1...bounds.tabs))
    link = MacLink(
      run: { _ in throw KageSSHError.closed }, watch: { _ in AsyncThrowingStream { $0.finish() } },
      chat: { [questions] _ in
        MacChat(
          frames: AsyncThrowingStream { $0.finish() }, ask: { ask in questions.asked.withLock { $0.append(ask) } })
      },
      close: {}, closed: {}, files: { ScriptedFiles.none }, named: { _, _ in ScriptedFiles.none },
      attach: { _, _ in throw KageSSHError.closed },
      upload: { _, _ in throw KageSSHError.closed }, traffic: { 0 })
  }

  var events: [Event] {
    var events: [Event] = []
    for conversation in 1...bounds.conversations where world.owners[conversation - 1] != 0 {
      let tab = world.owners[conversation - 1]
      if world.current[tab - 1] != conversation {
        events.append(.resumed(tab, conversation))
      } else if world.rows[conversation - 1] < bounds.rows {
        events.append(.rowWritten(conversation))
      }
    }
    if world.owners.contains(0) { events += (1...bounds.tabs).map { .newConversation($0) } }
    for (index, served) in world.served.enumerated() { events += gateEvents(index, served) }
    let mayOpen = !world.isConnected || world.served.count < bounds.channels
    for tab in 0...bounds.tabs where tab != world.viewed && (tab == 0 || mayOpen) { events.append(.viewed(tab)) }
    if world.isConnected {
      events.append(.drops)
    } else if world.viewed == 0 || world.served.count < bounds.channels {
      events.append(.reconnects)
    }
    if world.channel != nil, !world.isAsking, world.asked < bounds.asks, let shown = world.shown, shown.from > 0 {
      events.append(.asksForOlder)
    }
    return events
  }

  private func gateEvents(_ index: Int, _ served: Served) -> [Event] {
    var events: [Event] = served.pages.isEmpty ? [] : [.arrives(index)]
    guard served.isOpen else { return events }
    guard served.pages.count < bounds.framesOnTheWay else { return events }
    let current = world.current[served.tab - 1]
    let rows = world.rows[current - 1]
    if served.conversation != current {
      events += (0...max(0, rows - 1)).map { .gateOpens(index, from: $0) }
    } else if rows > served.sent {
      events.append(.gateAdds(index))
    }
    if let ask = served.asks.first {
      let isAboutThisOne = ask.conversation == served.conversation
      events += (0...(isAboutThisOne ? ask.before : 0)).map { .gateAnswers(index, from: $0) }
    }
    return events
  }

  /// Returns the promise the app breaks.
  mutating func take(_ event: Event) -> String? {
    landmarks = []
    switch event {
    case .rowWritten(let conversation): world.rows[conversation - 1] += 1
    case .newConversation(let tab):
      guard let unused = world.owners.firstIndex(of: 0) else { return nil }
      world.owners[unused] = tab
      world.current[tab - 1] = unused + 1
    case .resumed(let tab, let conversation):
      landmarks.insert(.resumed)
      world.current[tab - 1] = conversation
    case .gateOpens, .gateAdds, .gateAnswers: serve(event)
    case .arrives(let index):
      let page = world.served[index].pages.removeFirst()
      if world.channel != index + 1 { leave(index) }
      return arrives(page, on: index + 1)
    case .viewed(let tab):
      world.viewed = tab
      return surround()
    case .drops, .reconnects:
      world.isConnected = event == .reconnects
      return surround()
    case .asksForOlder:
      world.asked += 1
      return reduce(.olderWanted) ?? (world.isAsking ? nil : "doesn't ask for older messages")
    }
    return brokenPromise
  }

  private mutating func serve(_ event: Event) {
    switch event {
    case .gateOpens(let index, let from):
      let current = world.current[world.served[index].tab - 1]
      let rows = world.rows[current - 1]
      (world.served[index].conversation, world.served[index].sent) = (current, rows)
      world.served[index].pages.append(Page(kind: .opened, conversation: current, from: from, upTo: rows))
    case .gateAdds(let index):
      let served = world.served[index]
      let rows = world.rows[served.conversation - 1]
      world.served[index].sent = rows
      world.served[index].pages.append(
        Page(kind: .added, conversation: served.conversation, from: served.sent, upTo: rows))
    case .gateAnswers(let index, let from):
      let ask = world.served[index].asks.removeFirst()
      guard ask.conversation == world.served[index].conversation else { return }
      world.served[index].pages.append(
        Page(kind: .older, conversation: ask.conversation, from: from, upTo: ask.before))
    default: break
    }
  }

  private mutating func arrives(_ page: Page, on channel: Int) -> String? {
    let before = world
    let talk = ChatPages(
      conversation: String(page.conversation), rows: (0..<page.upTo).map { Self.entry(page.conversation, row: $0 + 1) })
    let sent = talk.page(from: page.from, upTo: page.upTo)
    let frame: DeviceChatFrame =
      switch page.kind {
      case .opened: .opened(sent)
      case .added: .added(sent)
      case .older: .older(sent)
      }
    let broken = reduce(.frame(.init(channel: channel, frame: frame)))
    if channel != before.channel {
      landmarks.insert(.lateFrameDropped)
      return broken ?? (world == before ? nil : "OnlyTheTabOnScreen: a frame of a channel that was left is shown")
    }
    note(page, before.shown, wasAsking: before.isAsking)
    return broken
  }

  private mutating func note(_ page: Page, _ before: Shown?, wasAsking: Bool) {
    let isSame = page.conversation == before?.conversation
    switch page.kind {
    case .opened where isSame:
      guard let before, page.from > 0 else { return }
      landmarks.insert(page.from <= before.upTo ? .joinedAfterADrop : .replacedAfterAGap)
    case .opened: if wasAsking { landmarks.insert(.waitEndedByAnotherConversation) }
    case .added: break
    case .older where page.from == page.upTo: landmarks.insert(.olderEmpty)
    case .older: landmarks.insert(isSame && page.upTo == before?.from ? .olderAdded : .olderIgnored)
    }
  }

  private static func entry(_ conversation: Int, row: Int) -> DeviceChatEntry.Kind {
    .assistant(text: "\(conversation).\(row)")
  }

  private mutating func surround() -> String? {
    let openLink = MacConnectionFeature.OpenLink(generation: world.served.count, link: link)
    return reduce(
      .surroundingsChanged(
        ChatFeature.Surroundings(
          link: world.isConnected ? openLink : nil,
          place: world.viewed == 0
            ? nil : ChatFeature.Place(tab: "tab \(world.viewed)", session: "session \(world.viewed)"))))
  }

  private mutating func reduce(_ action: ChatFeature.Action) -> String? {
    _ = ChatFeature().reduce(into: &app, action: action)
    if let channel = app.channel, channel.number > world.served.count {
      world.served.append(Served(tab: world.viewed))
      if channel.session != "session \(world.viewed)" { return "opens another tab's chat" }
    }
    for index in world.served.indices where index + 1 != app.channel?.number { leave(index) }
    (world.channel, world.hasOpened) = (app.channel?.number, app.channel?.hasOpened ?? false)
    world.isAsking = app.isAskingForOlder
    world.shown = app.rows.map(Shown.init)
    let asked = questions.asked.withLock { asked in
      defer { asked = [] }
      return asked
    }
    for case .older(let conversation, let before) in asked {
      guard let channel = world.channel else { return "asks without a channel" }
      world.served[channel - 1].asks.append(
        Ask(conversation: Int(conversation) ?? 0, before: Int(before / ChatPages.rowLength)))
    }
    return brokenPromise
  }

  private mutating func leave(_ index: Int) {
    let pages = world.served[index].pages
    world.served[index] = Served(tab: pages.isEmpty ? 0 : world.served[index].tab, isOpen: false, pages: pages)
  }

  private var brokenPromise: String? {
    if world.isConnected, world.viewed != 0, world.channel == nil { return "no chat channel for the tab on screen" }
    if app.problem != nil { return "says \(app.problem?.message ?? "")" }
    if let shown = world.shown {
      let texts = shown.from < shown.upTo ? (shown.from + 1...shown.upTo).map { "\(shown.conversation).\($0)" } : []
      let lines = app.rows?.lines.map(\.text) ?? []
      if lines != texts { return "OnceAndInOrder: shows \(lines), not \(texts)" }
      if shown.upTo > world.rows[shown.conversation - 1] { return "OnlyWholeRows: shows a row that isn't there" }
      if world.viewed == 0 || world.owners[shown.conversation - 1] != world.viewed {
        return "OnlyTheTabOnScreen: shows conversation \(shown.conversation) in tab \(world.viewed)"
      }
    }
    return staysBehind ? "CatchesUp: stays at \(world.shown.map { "\($0)" } ?? "nothing")" : nil
  }

  private var staysBehind: Bool {
    guard let channel = world.channel else { return false }
    let served = world.served[channel - 1]
    let current = world.current[served.tab - 1]
    let isAtRest =
      served.pages.isEmpty && served.asks.isEmpty && served.conversation == current
      && served.sent == world.rows[current - 1]
    guard isAtRest else { return false }
    return world.shown?.conversation != current || world.shown?.upTo != served.sent || world.isAsking
  }
}

extension ChatWalk.Shown {
  fileprivate init(_ rows: ChatRows) {
    self.init(
      conversation: Int(rows.conversation) ?? 0, from: Int(rows.from / ChatPages.rowLength),
      upTo: Int(rows.upTo / ChatPages.rowLength))
  }
}
