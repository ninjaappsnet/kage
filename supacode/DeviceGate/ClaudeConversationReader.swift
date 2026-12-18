import Darwin
import Foundation

/// Cuts a conversation file into pages of whole rows. A row that is still being written is never read.
nonisolated struct ClaudeConversationReader: Sendable {
  nonisolated struct Limits: Sendable {
    var entries = 60
    var encoded = 512 << 10
    var scanned: Int64 = 4 << 20
    /// How far back the first page looks for a message when there are only other rows.
    var farthest: Int64 = 32 << 20
    var row = 32 << 20
    var encodedRow = 1 << 20
  }

  nonisolated struct Rows: Equatable, Sendable {
    var from: Int64
    var upTo: Int64
    var entries: [DeviceChatEntry] = []
    var messages = 0
    var strange = 0

    /// Rows were there and none of them could be read as a message.
    var isUnreadable: Bool { messages == 0 && strange > 0 }
  }

  var file: ClaudeConversationFile
  var limits = Limits()
  var chunk: Int64 = 256 << 10

  func end(of size: Int64) -> Int64 {
    var upper = size
    while upper > 0 {
      let lower = max(0, upper - chunk)
      if let last = Self.newlines(in: file.read(lower..<upper)).last { return lower + Int64(last) + 1 }
      upper = lower
    }
    return 0
  }

  func isRowStart(_ offset: Int64) -> Bool {
    offset == 0 || offset > 0 && file.read(offset - 1..<offset) == Data([Self.newline])
  }

  func rows(before end: Int64, isFirstPage: Bool = false) -> Rows {
    var page = Rows(from: end, upTo: end)
    var backwards = BackwardRows(file: file, end: end, chunk: chunk, longest: limits.row)
    var budget = Budget(limits)
    var older: [[DeviceChatEntry]] = []
    while let (offset, data) = backwards.next() {
      let row = read(data, at: offset, &budget, &page)
      page.from = offset
      older.append(row)
      let scanned = end - page.from
      let reach = isFirstPage && page.messages == 0 ? limits.farthest : limits.scanned
      if budget.isSpent || scanned >= reach { break }
    }
    page.entries = older.reversed().flatMap { $0 }
    return page
  }

  /// Nil while no whole row follows.
  func rows(after start: Int64, size: Int64) -> Rows? {
    var page = Rows(from: start, upTo: start)
    var budget = Budget(limits)
    while !budget.isSpent, page.upTo - start < limits.scanned,
      let (data, next) = row(at: page.upTo, size: size)
    {
      page.entries += read(data, at: page.upTo, &budget, &page)
      page.upTo = next
    }
    return page.upTo > start ? page : nil
  }

  /// The row that starts here, without its data when it is too long to read, and where the next one starts.
  func row(at start: Int64, size: Int64) -> (data: Data?, next: Int64)? {
    var held = Data()
    var lower = start
    while lower < size {
      let data = file.read(lower..<min(size, lower + chunk))
      guard !data.isEmpty else { return nil }
      if let newline = data.firstIndex(of: Self.newline) {
        let length = data.distance(from: data.startIndex, to: newline)
        let isShort = Int(lower - start) + length <= limits.row
        return (isShort ? held + data.prefix(length) : nil, lower + Int64(length) + 1)
      }
      if held.count <= limits.row { held += data }
      lower += Int64(data.count)
    }
    return nil
  }

  private struct Budget {
    var entries: Int
    var encoded: Int

    init(_ limits: Limits) {
      entries = limits.entries
      encoded = limits.encoded
    }

    var isSpent: Bool { entries <= 0 || encoded <= 0 }
  }

  private func read(
    _ data: Data?, at offset: Int64, _ budget: inout Budget, _ page: inout Rows
  ) -> [DeviceChatEntry] {
    var row = data.map { ClaudeConversation.row($0, at: offset) } ?? ClaudeConversation.notShown(at: offset)
    var encoded = Self.encodedSize(row.entries)
    if encoded > limits.encodedRow {
      row = ClaudeConversation.notShown(at: offset)
      encoded = Self.encodedSize(row.entries)
    }
    budget.entries -= row.entries.count
    budget.encoded -= encoded
    switch row.reading {
    case .message: page.messages += 1
    case .brokenMessage, .unknown: page.strange += 1
    case .bookkeeping: break
    }
    return row.entries
  }

  private static func encodedSize(_ entries: [DeviceChatEntry]) -> Int {
    entries.isEmpty ? 0 : (try? JSONEncoder().encode(entries).count) ?? 0
  }

  fileprivate static let newline = UInt8(ascii: "\n")

  fileprivate static func newlines(in data: Data) -> [Int] {
    data.withUnsafeBytes { bytes in
      guard let base = bytes.baseAddress else { return [] }
      var found: [Int] = []
      var offset = 0
      while offset < bytes.count, let hit = memchr(base + offset, Int32(newline), bytes.count - offset) {
        let index = UnsafeRawPointer(hit) - base
        found.append(index)
        offset = index + 1
      }
      return found
    }
  }
}

nonisolated private struct BackwardRows {
  let file: ClaudeConversationFile
  let chunk: Int64
  let longest: Int
  private var lower: Int64
  private var end: Int64
  private var data = Data()
  private var newlines: [Int] = []
  private var held: [Data] = []
  private var heldCount = 0

  init(file: ClaudeConversationFile, end: Int64, chunk: Int64, longest: Int) {
    self.file = file
    self.chunk = chunk
    self.longest = longest
    self.end = max(0, end - 1)
    lower = self.end
    isDone = end <= 0
  }

  private var isDone: Bool

  /// The row that ends where the last one given began; its data is nil when it is too long to read.
  mutating func next() -> (offset: Int64, data: Data?)? {
    guard !isDone else { return nil }
    while true {
      if let newline = newlines.popLast() {
        let offset = lower + Int64(newline) + 1
        let row = finish(with: data[newline + 1..<Int(end - lower)])
        end = lower + Int64(newline)
        return (offset, row)
      }
      hold(data.prefix(Int(end - lower)))
      guard lower > 0 else {
        isDone = true
        return (0, finish(with: Data()))
      }
      end = lower
      lower = max(0, lower - chunk)
      data = file.read(lower..<end)
      guard data.count == Int(end - lower) else {
        isDone = true
        return nil
      }
      newlines = ClaudeConversationReader.newlines(in: data)
    }
  }

  private mutating func hold(_ part: Data) {
    heldCount += part.count
    if heldCount <= longest { held.append(part) } else { held = [] }
  }

  private mutating func finish(with first: Data) -> Data? {
    let isShort = heldCount + first.count <= longest
    let row = isShort ? held.reversed().reduce(into: Data(first)) { $0 += $1 } : nil
    held = []
    heldCount = 0
    return row
  }
}
