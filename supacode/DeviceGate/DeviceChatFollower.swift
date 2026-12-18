import Foundation

/// What a tab's conversation is right now.
nonisolated enum ClaudeConversationPlace: Sendable {
  case notKnownYet
  case unreadable
  case session(String, ClaudeConversationFile?)
}

/// Decides what a paired device hears about a conversation, one turn at a time (formal/ios-chat/Chat.tla).
/// Each turn opens, answers or adds, never two of them.
nonisolated struct DeviceChatFollower {
  nonisolated enum Turn: Equatable, Sendable {
    case send(DeviceChatFrame)
    case refused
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
    case .notKnownYet: return .idle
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
    next.isReadable = !rows.isUnreadable
    next.reached(rows.upTo)
    followed = next
    return .send(next.isReadable ? .opened(next.page(rows)) : .unreadable)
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
    if !next.isReadable, rows.messages > 0 { return open(next.key, reader.file, rewrites: next.rewrites) }
    next.reached(rows.upTo)
    followed = next
    return next.isReadable ? .send(.added(next.page(rows))) : .ignored
  }

  private func answer(_ ask: DeviceChatAsk) -> Turn {
    guard let followed, followed.isReadable, ask.conversation == followed.conversation else { return .ignored }
    guard let reader = followed.reader else { return .refused }
    switch ask {
    case .older(_, let before):
      guard before > 0, before <= followed.upTo, reader.isRowStart(before) else { return .refused }
      let rows = reader.rows(before: before)
      return rows.from < before ? .send(.older(followed.page(rows))) : .refused
    case .details(_, let toolUseID, let stepAt, let resultAt):
      guard let step = followed.row(stepAt) else { return .refused }
      var result: ClaudeConversation.Found?
      if let resultAt {
        guard let found = followed.row(resultAt) else { return .refused }
        result = found
      }
      let details = ClaudeConversation.details(
        of: toolUseID, step: step, result: result, in: followed.conversation)
      return details.map { .send(.details($0)) } ?? .refused
    }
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
  var isReadable = true
  var isLost = false
  private(set) var upTo: Int64 = 0
  var seen: ClaudeConversationFile.Stamp?
  private var mark = Data()

  static let lost: Followed = {
    var lost = Followed(key: Key(session: ""))
    lost.isReadable = false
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
}
