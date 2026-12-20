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
    case disturbed
    case idle
  }

  let home: String
  var limits = ClaudeConversationReader.Limits()
  private(set) var asks: [DeviceChatAsk] = []
  private var followed: Followed?
  private let lastRow: DeviceChatLastRow?

  init(home: String, limits: ClaudeConversationReader.Limits = .init(), lastRow: DeviceChatLastRow? = nil) {
    self.home = home
    self.limits = limits
    self.lastRow = lastRow
  }

  mutating func receive(_ ask: DeviceChatAsk) { asks.append(ask) }

  mutating func turn(at place: ClaudeConversationPlace) -> Turn {
    switch place {
    case .notKnownYet: return dropAsk()
    case .unreadable:
      guard followed?.isLost != true else { return dropAsk() }
      followed = .lost
      return .send(.unreadable)
    case .session(let session, let file):
      let key = ClaudeConversationKey(session: session, file: file?.identity)
      guard let followed else { return open(key, file, goingOnAfter: lastRow.flatMap(key.lastRow)) }
      guard followed.key == key else { return open(key, file) }
      return asks.first.map { answer($0) } ?? add()
    }
  }

  private mutating func dropAsk() -> Turn {
    guard !asks.isEmpty else { return .idle }
    asks.removeFirst()
    return .ignored
  }

  private mutating func open(
    _ key: ClaudeConversationKey, _ file: ClaudeConversationFile?, goingOnAfter last: LastRow? = nil
  ) -> Turn {
    var next = Followed(key: key)
    guard let file, let stamp = file.stamp else {
      followed = next
      return .send(.opened(next.page(.init(from: 0, upTo: 0))))
    }
    let reader = ClaudeConversationReader(file: file, home: home, limits: limits)
    let read = reader.whileUncut(stamp.size) { end in
      (rows: reader.rows(before: end.offset, isFirstPage: true), mark: end.mark, stands: last?.stands(in: reader))
    }
    guard let (rows, mark, stands) = read else { return .disturbed }
    if let last, stands == true { next.last.version = last.version }
    next.reader = reader
    next.contents = reader.contents(of: rows)
    (next.last.upTo, next.last.mark) = (rows.upTo, mark)
    followed = next
    return .send(next.contents == .unreadable ? .unreadable : .opened(next.page(rows)))
  }

  private mutating func add() -> Turn {
    guard var next = followed, let reader = next.reader, let stamp = reader.file.stamp, stamp != next.seen else {
      return .idle
    }
    let read = reader.whileUncut(stamp.size) { end in
      let rows = reader.rows(after: next.last.upTo, size: end.offset)
      return (rows: rows, mark: rows.flatMap { reader.mark(at: $0.upTo) }, stands: next.last.stands(in: reader))
    }
    guard let (rows, mark, stands) = read else { return .disturbed }
    guard stands else { return open(next.key, reader.file) }
    guard let rows else {
      next.seen = stamp
      followed = next
      return .idle
    }
    switch (next.contents, rows.contents) {
    case (.unreadable, .readable), (.empty, .unreadable): return open(next.key, reader.file, goingOnAfter: next.last)
    case (.empty, let contents): next.contents = contents
    case (.readable, _), (.unreadable, _): break
    }
    (next.last.upTo, next.last.mark) = (rows.upTo, mark)
    followed = next
    return next.contents == .unreadable ? .ignored : .send(.added(next.page(rows)))
  }

  private mutating func answer(_ ask: DeviceChatAsk) -> Turn {
    guard let followed else { return dropAsk() }
    let isItsOwn = followed.contents != .unreadable && ask.conversation == followed.conversation
    var answer: DeviceChatFrame?
    if let reader = followed.reader, let stamp = reader.file.stamp {
      let read = reader.whileUncut(stamp.size) { _ in
        (frame: isItsOwn ? followed.answer(ask) : nil, stands: followed.last.stands(in: reader))
      }
      guard let read else { return .disturbed }
      guard read.stands else { return open(followed.key, reader.file) }
      answer = read.frame
    }
    asks.removeFirst()
    guard isItsOwn else { return .ignored }
    return answer.map(Turn.send) ?? .refused(ask.answeredWithNothing)
  }
}

nonisolated struct ClaudeConversationKey: Equatable {
  var session: String
  var file: ClaudeConversationFile.Identity?

  /// Names the file as long as nothing is cut off its end, also to other gates.
  func conversation(_ version: UUID) -> String {
    file.map { "\(session):\($0.inode):\($0.born):\(version.uuidString)" } ?? session
  }

  /// The version in a name of this file, nil when it names anything else.
  func version(in conversation: String) -> UUID? {
    guard file != nil, let name = conversation.split(separator: ":").last, let version = UUID(uuidString: String(name)),
      self.conversation(version) == conversation
    else { return nil }
    return version
  }

  fileprivate func lastRow(_ device: DeviceChatLastRow) -> LastRow? {
    version(in: device.conversation).map { LastRow(version: $0, upTo: device.upTo, mark: device.mark) }
  }
}

/// The last row sent of a version of a file. Claude cuts only the end, so where it still stands, nothing was cut.
nonisolated private struct LastRow {
  var version = UUID()
  var upTo: Int64 = 0
  var mark: String?

  func stands(in reader: ClaudeConversationReader) -> Bool { reader.mark(at: upTo) == mark }
}

nonisolated private struct Followed {
  var key: ClaudeConversationKey
  var last = LastRow()
  var reader: ClaudeConversationReader?
  var contents = ClaudeConversationReader.Contents.empty
  var isLost = false
  var seen: ClaudeConversationFile.Stamp?

  static let lost = Followed(key: ClaudeConversationKey(session: ""), contents: .unreadable, isLost: true)

  var conversation: String { key.conversation(last.version) }

  func page(_ rows: ClaudeConversationReader.Rows) -> DeviceChatPage {
    DeviceChatPage(
      conversation: conversation, from: rows.from, upTo: rows.upTo, entries: rows.entries,
      mark: rows.upTo == last.upTo ? last.mark : nil)
  }

  func row(_ entryID: String) -> ClaudeConversation.Found? {
    guard let reader, let place = ClaudeConversation.Place(entryID), place.offset < last.upTo,
      reader.isRowStart(place.offset), let data = reader.row(at: place.offset, size: last.upTo)?.data
    else { return nil }
    return ClaudeConversation.Found(row: data, place: place)
  }

  func answer(_ ask: DeviceChatAsk) -> DeviceChatFrame? {
    switch ask {
    case .older(_, let before):
      guard let reader, before > 0, before <= last.upTo, reader.isRowStart(before) else { return nil }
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
