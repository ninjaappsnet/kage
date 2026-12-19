/// What the chat shows of one conversation: every row of its file from one position to another, each once.
struct ChatRows: Equatable, Sendable {
  private(set) var conversation: String
  private(set) var from: Int64
  private(set) var upTo: Int64
  private var mark: String?
  private(set) var lines: [ChatLine] = []
  private(set) var entries: [DeviceChatEntry] {
    didSet { lines = ChatLine.lines(entries) }
  }

  init(_ page: DeviceChatPage) {
    (conversation, from, upTo, entries) = (page.conversation, page.from, page.upTo, page.entries)
    mark = page.mark
    lines = ChatLine.lines(entries)
  }

  var hasOlder: Bool { from > 0 }

  var lastRow: DeviceChatLastRow? {
    mark.map { DeviceChatLastRow(conversation: conversation, upTo: upTo, mark: $0) }
  }

  /// The newest rows, which a channel starts with. Rows shown before stay only when the new ones reach them.
  mutating func opened(_ page: DeviceChatPage) {
    guard page.conversation == conversation, isReached(by: page) else {
      self = ChatRows(page)
      return
    }
    entries = entries.filter { $0.row < page.from } + page.entries
    (from, upTo, mark) = (min(from, page.from), page.upTo, page.mark)
  }

  /// Whether the page begins no later than the end of the last shown row, so that no row between them is missing.
  private func isReached(by page: DeviceChatPage) -> Bool { page.from <= upTo }

  /// Returns whether the page goes on where the shown rows end.
  mutating func added(_ page: DeviceChatPage) -> Bool {
    guard page.conversation == conversation, page.from == upTo else { return false }
    entries += page.entries
    (upTo, mark) = (page.upTo, page.mark)
    return true
  }

  /// Takes a page only when it ends where the shown rows begin.
  mutating func older(_ page: DeviceChatPage) {
    guard page.conversation == conversation, page.upTo == from else { return }
    entries = page.entries + entries
    from = page.from
  }
}

extension DeviceChatEntry {
  /// Where the entry's row begins in the conversation file.
  fileprivate var row: Int64 { Int64(id.prefix { $0 != "." }) ?? 0 }
}
