/// What the chat shows of one conversation: every row of its file from one position to another, each once.
struct ChatRows: Equatable, Sendable {
  private(set) var conversation: String
  private(set) var from: Int64
  private(set) var upTo: Int64
  private(set) var lines: [ChatLine] = []
  private(set) var entries: [DeviceChatEntry]

  init(_ page: DeviceChatPage) {
    (conversation, from, upTo, entries) = (page.conversation, page.from, page.upTo, page.entries)
    lines = ChatLine.lines(entries)
  }

  var hasOlder: Bool { from > 0 }
}
