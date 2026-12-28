import Foundation
import Synchronization

@testable import KageMobileKit

/// The real chat reducer against the Mac of formal/ios-chat/Chat.tla: a value, so that a search can go on from it in
/// every direction. A row is the number of cuts made before it was written, so one that took a cut row's place differs
/// from it. Rows are written whole here; that the gate sends no half row is the Mac's side of the model. A channel the
/// app has left sends nothing new: the app can't tell that from what was on its way already.
struct ChatWalk {
  struct Bounds {
    var tabs: Int
    var conversations: Int
    var rows: Int
    var cuts = 0
    var channels: Int
    var asks: Int
    var framesOnTheWay: Int
  }

  enum Event: Hashable {
    case rowWritten(Int)
    case cut(Int, keeping: Int)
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
    case cutSeenWhileConnected
    case startedOverAfterACut
    case startedOverWhereTheShownRowsEnded
  }

  /// A file as long as nothing is cut off it.
  struct Version: Hashable {
    var conversation: Int
    var number: Int

    var name: String { "\(conversation)v\(number)" }
  }

  struct Page: Hashable {
    enum Kind { case opened, added, older }

    var kind: Kind
    var version: Version
    var from: Int
    var rows: [Int]

    var upTo: Int { from + rows.count }
  }

  struct Ask: Hashable {
    var conversation: String
    var before: Int
  }

  struct LastRow: Hashable {
    var version: Version
    var upTo: Int
    var row: Int?
  }

  struct Served: Hashable {
    var tab: Int
    var isOpen = true
    var had: DeviceChatLastRow?
    var sent: LastRow?
    var pages: [Page] = []
    var asks: [Ask] = []
  }

  struct Shown: Hashable {
    var conversation: String
    var from: Int
    var upTo: Int
    var texts: [String]
  }

  struct World: Hashable {
    var rows: [[Int]]
    var cuts = 0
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
    let had = Mutex<DeviceChatLastRow?>(nil)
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
      rows: conversations.map { _ in [] }, owners: conversations.map { $0 <= bounds.tabs ? $0 : 0 },
      current: Array(1...bounds.tabs))
    link = MacLink(
      run: { _, _ in throw KageSSHError.closed }, watch: { _ in AsyncThrowingStream { $0.finish() } },
      chat: { [questions] _, lastRow, _ in
        questions.had.withLock { $0 = lastRow }
        return MacChat(
          frames: AsyncThrowingStream { $0.finish() }, ask: { ask in questions.asked.withLock { $0.append(ask) } })
      },
      close: {}, closed: {}, files: { ScriptedFiles.none }, named: { _, _ in ScriptedFiles.none },
      type: { _ in throw KageSSHError.closed }, say: { _, _, _ in throw KageSSHError.closed },
      upload: { _, _, _ in throw KageSSHError.closed }, traffic: { 0 })
  }

  var events: [Event] {
    var events: [Event] = []
    for conversation in 1...bounds.conversations where world.owners[conversation - 1] != 0 {
      let tab = world.owners[conversation - 1]
      if world.current[tab - 1] != conversation {
        events.append(.resumed(tab, conversation))
      } else {
        let count = world.rows[conversation - 1].count
        if count < bounds.rows { events.append(.rowWritten(conversation)) }
        if world.cuts < bounds.cuts { events += (0..<count).map { .cut(conversation, keeping: $0) } }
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
    let count = world.rows[world.current[served.tab - 1] - 1].count
    if mustOpen(served) { return events + (0...max(0, count - 1)).map { .gateOpens(index, from: $0) } }
    guard let sent = served.sent else { return events }
    if count > sent.upTo { events.append(.gateAdds(index)) }
    if let ask = served.asks.first {
      let canRead = ask.conversation == sent.version.name && ask.before <= sent.upTo
      events += (canRead ? 0...ask.before : ask.before...ask.before).map { .gateAnswers(index, from: $0) }
    }
    return events
  }

  private func mustOpen(_ served: Served) -> Bool {
    guard let sent = served.sent, sent.version.conversation == world.current[served.tab - 1] else { return true }
    return !stands(sent)
  }

  private func stands(_ last: LastRow) -> Bool {
    let rows = world.rows[last.version.conversation - 1]
    return last.upTo <= rows.count && last.row == (last.upTo > 0 ? rows[last.upTo - 1] : nil)
  }

  /// Returns the promise the app breaks.
  mutating func take(_ event: Event) -> String? {
    landmarks = []
    switch event {
    case .rowWritten(let conversation): world.rows[conversation - 1].append(world.cuts)
    case .cut(let conversation, let keeping):
      world.rows[conversation - 1].removeSubrange(keeping...)
      world.cuts += 1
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
      let served = world.served[index]
      let current = world.current[served.tab - 1]
      let rows = world.rows[current - 1]
      if served.sent?.version.conversation == current { landmarks.insert(.cutSeenWhileConnected) }
      let version =
        served.sent == nil ? versionGoingOn(served.had, in: current) : nil
      sends(
        .opened, version ?? Version(conversation: current, number: 10 * (index + 1) + world.cuts), from, rows, index)
      world.served[index].had = nil
    case .gateAdds(let index):
      guard let sent = world.served[index].sent else { return }
      sends(.added, sent.version, sent.upTo, world.rows[sent.version.conversation - 1], index)
    case .gateAnswers(let index, let from):
      let ask = world.served[index].asks.removeFirst()
      guard let version = world.served[index].sent?.version, ask.conversation == version.name else { return }
      let rows = Array(world.rows[version.conversation - 1].prefix(ask.before).dropFirst(from))
      world.served[index].pages.append(Page(kind: .older, version: version, from: from, rows: rows))
    default: break
    }
  }

  private mutating func sends(_ kind: Page.Kind, _ version: Version, _ from: Int, _ rows: [Int], _ index: Int) {
    world.served[index].pages.append(
      Page(kind: kind, version: version, from: from, rows: Array(rows.dropFirst(from))))
    world.served[index].sent = LastRow(version: version, upTo: rows.count, row: rows.last)
  }

  private func versionGoingOn(_ had: DeviceChatLastRow?, in conversation: Int) -> Version? {
    guard let had else { return nil }
    let parts = had.conversation.split(separator: "v").compactMap { Int($0) }
    let upTo = Int(had.upTo / ChatPages.rowLength)
    let rows = world.rows[conversation - 1]
    guard parts.count == 2, parts[0] == conversation, upTo > 0, upTo <= rows.count,
      had.mark == Self.mark(rows[upTo - 1])
    else { return nil }
    return Version(conversation: conversation, number: parts[1])
  }

  private static func mark(_ row: Int) -> String { "after \(row) cuts" }

  private mutating func arrives(_ page: Page, on channel: Int) -> String? {
    let before = world
    let length = ChatPages.rowLength
    let sent = DeviceChatPage(
      conversation: page.version.name, from: Int64(page.from) * length, upTo: Int64(page.upTo) * length,
      entries: page.rows.enumerated().map { index, row in
        DeviceChatEntry(
          id: ChatPages.id(row: page.from + index + 1),
          kind: .assistant(text: Self.text(page.version.conversation, page.from + index + 1, row)), isCut: false)
      }, mark: page.kind == .older ? nil : page.rows.last.map(Self.mark))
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
    return broken ?? (startsOverForNothing(page, before.shown) ? "KeepsWhatItHas: starts over, nothing was cut" : nil)
  }

  private func startsOverForNothing(_ page: Page, _ before: Shown?) -> Bool {
    guard page.kind == .opened, let before, !before.texts.isEmpty, page.from <= before.upTo,
      before.texts == inFile(page.version.conversation, before.from, before.upTo)
    else { return false }
    return world.shown?.from != min(before.from, page.from)
  }

  private func inFile(_ conversation: Int, _ from: Int, _ upTo: Int) -> [String] {
    world.rows[conversation - 1].enumerated().dropFirst(from).prefix(upTo - from)
      .map { Self.text(conversation, $0.offset + 1, $0.element) }
  }

  private mutating func note(_ page: Page, _ before: Shown?, wasAsking: Bool) {
    let isSame = page.version.name == before?.conversation
    switch page.kind {
    case .opened where isSame:
      guard let before, page.from > 0 else { return }
      landmarks.insert(page.from <= before.upTo ? .joinedAfterADrop : .replacedAfterAGap)
    case .opened:
      if wasAsking { landmarks.insert(.waitEndedByAnotherConversation) }
      guard let before, before.upTo > 0, before.conversation.hasPrefix("\(page.version.conversation)v") else { return }
      landmarks.insert(.startedOverAfterACut)
      if page.from == before.upTo { landmarks.insert(.startedOverWhereTheShownRowsEnded) }
    case .added: break
    case .older where page.rows.isEmpty: landmarks.insert(.olderEmpty)
    case .older: landmarks.insert(isSame && page.upTo == before?.from ? .olderAdded : .olderIgnored)
    }
  }

  private static func text(_ conversation: Int, _ number: Int, _ row: Int) -> String {
    "\(conversation).\(number).\(row)"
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
      world.served.append(Served(tab: world.viewed, had: questions.had.withLock { $0 }))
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
        Ask(conversation: conversation, before: Int(before / ChatPages.rowLength)))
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
      let conversation = Int(shown.conversation.prefix { $0 != "v" }) ?? 0
      let places = shown.from < shown.upTo ? (shown.from + 1...shown.upTo).map { "\(conversation).\($0)." } : []
      let isInOrder = places.count == shown.texts.count && zip(places, shown.texts).allSatisfy { $1.hasPrefix($0) }
      if !isInOrder { return "OnceAndInOrder: shows \(shown.texts), not \(places)" }
      if bounds.cuts == 0, shown.texts != inFile(conversation, shown.from, shown.upTo) {
        return "OnlyWholeRows: shows \(shown.texts), not what is in the file"
      }
      if world.viewed == 0 || conversation == 0 || world.owners[conversation - 1] != world.viewed {
        return "OnlyTheTabOnScreen: shows conversation \(shown.conversation) in tab \(world.viewed)"
      }
    }
    return staysBehind ? "CatchesUp: stays at \(world.shown.map { "\($0)" } ?? "nothing")" : nil
  }

  private var staysBehind: Bool {
    guard let channel = world.channel else { return false }
    let served = world.served[channel - 1]
    let current = world.current[served.tab - 1]
    let count = world.rows[current - 1].count
    let isAtRest = served.pages.isEmpty && served.asks.isEmpty && !mustOpen(served) && served.sent?.upTo == count
    guard isAtRest else { return false }
    guard let shown = world.shown, shown.conversation == served.sent?.version.name, !world.isAsking else { return true }
    return shown.upTo != count || shown.texts != inFile(current, shown.from, count)
  }
}

extension ChatWalk.Shown {
  fileprivate init(_ rows: ChatRows) {
    self.init(
      conversation: rows.conversation, from: Int(rows.from / ChatPages.rowLength),
      upTo: Int(rows.upTo / ChatPages.rowLength), texts: rows.lines.map(\.text))
  }
}
