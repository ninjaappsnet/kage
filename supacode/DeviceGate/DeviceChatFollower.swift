import Foundation

nonisolated enum ClaudeConversationPlace: Sendable {
  case notKnownYet
  case unreadable
  case session(String, ClaudeConversationFile?)
}

nonisolated struct DeviceChatFollower {
  nonisolated enum Turn: Equatable, Sendable {
    case send(DeviceChatFrame)
    case refused(DeviceChatFrame)
    case ignored
    case idle
  }

  var limits = ClaudeConversationReader.Limits()
  private(set) var asks: [DeviceChatAsk] = []
  private var followed: Followed?

  init(limits: ClaudeConversationReader.Limits = .init()) { self.limits = limits }

  mutating func receive(_ ask: DeviceChatAsk) { asks.append(ask) }

  mutating func turn(at place: ClaudeConversationPlace) -> Turn {
    switch place {
    case .notKnownYet: return dropAsk()
    case .unreadable:
      guard followed?.isLost != true else { return dropAsk() }
      followed = .lost
      return .send(.unreadable)
    case .session(let session, let file):
      let key = Key(session: session, file: file?.identity)
      guard let followed, followed.key == key, !followed.wasRewritten else {
        let rewrites = followed.map { $0.key == key ? $0.rewrites + 1 : 0 } ?? 0
        return open(key, file, rewrites: rewrites)
      }
      return asks.isEmpty ? add() : answer(asks.removeFirst())
    }
  }

  private mutating func dropAsk() -> Turn {
    guard !asks.isEmpty else { return .idle }
    asks.removeFirst()
    return .ignored
  }

  private mutating func open(_ key: Key, _ file: ClaudeConversationFile?, rewrites: Int) -> Turn {
    var next = Followed(key: key, rewrites: rewrites)
    guard let file, let stamp = file.stamp else {
      followed = next
      return .send(.opened(next.page(.init(from: 0, upTo: 0))))
    }
    let reader = ClaudeConversationReader(file: file, limits: limits)
    let rows = reader.rows(before: reader.end(of: stamp.size), isFirstPage: true)
    next.reader = reader
    next.contents = reader.contents(of: rows)
    next.reached(rows.upTo)
    followed = next
    return .send(next.contents == .unreadable ? .unreadable : .opened(next.page(rows)))
  }

  private mutating func add() -> Turn {
    guard var next = followed, let reader = next.reader, let stamp = reader.file.stamp, stamp != next.seen else {
      return .idle
    }
    guard let rows = reader.rows(after: next.upTo, size: stamp.size) else {
      next.seen = stamp
      followed = next
      return .idle
    }
    switch (next.contents, rows.contents) {
    case (.unreadable, .readable), (.empty, .unreadable): return open(next.key, reader.file, rewrites: next.rewrites)
    case (.empty, let contents): next.contents = contents
    case (.readable, _), (.unreadable, _): break
    }
    next.reached(rows.upTo)
    followed = next
    return next.contents == .unreadable ? .ignored : .send(.added(next.page(rows)))
  }

  private func answer(_ ask: DeviceChatAsk) -> Turn {
    guard let followed, followed.contents != .unreadable, ask.conversation == followed.conversation else {
      return .ignored
    }
    return followed.answer(ask).map(Turn.send) ?? .refused(ask.answeredWithNothing)
  }
}

nonisolated private struct Key: Equatable {
  var session: String
  var file: ClaudeConversationFile.Identity?
}

nonisolated private struct Followed {
  static let longestMark: Int64 = 1024

  var key: Key
  var rewrites = 0
  var reader: ClaudeConversationReader?
  var contents = ClaudeConversationReader.Contents.empty
  var isLost = false
  private(set) var upTo: Int64 = 0
  var seen: ClaudeConversationFile.Stamp?
  private var mark = Data()

  static let lost: Followed = {
    var lost = Followed(key: Key(session: ""))
    lost.contents = .unreadable
    lost.isLost = true
    return lost
  }()

  init(key: Key, rewrites: Int = 0) {
    self.key = key
    self.rewrites = rewrites
  }

  var conversation: String {
    guard let file = key.file else { return key.session }
    return "\(key.session):\(file.inode):\(file.born)" + (rewrites > 0 ? ":\(rewrites)" : "")
  }

  /// Claude can cut the end off its file and write on from there.
  var wasRewritten: Bool {
    guard let reader, reader.file.stamp != seen else { return false }
    return tail(reader) != mark
  }

  mutating func reached(_ offset: Int64) {
    upTo = offset
    mark = reader.map(tail) ?? Data()
  }

  func page(_ rows: ClaudeConversationReader.Rows) -> DeviceChatPage {
    DeviceChatPage(conversation: conversation, from: rows.from, upTo: rows.upTo, entries: rows.entries)
  }

  func row(_ entryID: String) -> ClaudeConversation.Found? {
    guard let reader, let place = ClaudeConversation.Place(entryID), place.offset < upTo,
      reader.isRowStart(place.offset), let data = reader.row(at: place.offset, size: upTo)?.data
    else { return nil }
    return ClaudeConversation.Found(row: data, place: place)
  }

  func answer(_ ask: DeviceChatAsk) -> DeviceChatFrame? {
    switch ask {
    case .older(_, let before):
      guard let reader, before > 0, before <= upTo, reader.isRowStart(before) else { return nil }
      let rows = reader.rows(before: before)
      return rows.from < before ? .older(page(rows)) : nil
    case .details(_, let toolUseID, let stepAt, let resultAt):
      guard let step = row(stepAt) else { return nil }
      let result = resultAt.flatMap(row)
      guard (result == nil) == (resultAt == nil) else { return nil }
      return ClaudeConversation.details(of: toolUseID, step: step, result: result, in: conversation)
        .map(DeviceChatFrame.details)
    }
  }

  private func tail(_ reader: ClaudeConversationReader) -> Data {
    reader.file.read(max(0, upTo - Self.longestMark)..<upTo)
  }
}

nonisolated extension DeviceChatAsk {
  fileprivate var conversation: String {
    switch self {
    case .older(let conversation, _), .details(let conversation, _, _, _): conversation
    }
  }

  fileprivate var answeredWithNothing: DeviceChatFrame {
    switch self {
    case .older(let conversation, let before):
      .older(DeviceChatPage(conversation: conversation, from: before, upTo: before, entries: []))
    case .details(let conversation, let toolUseID, _, _):
      .details(
        DeviceChatDetails(
          conversation: conversation, toolUseID: toolUseID, path: nil, input: "", diff: nil, output: nil, isCut: false))
    }
  }
}
