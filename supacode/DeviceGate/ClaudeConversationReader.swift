import CryptoKit
import Darwin
import Foundation

nonisolated struct ClaudeConversationReader: Sendable {
  nonisolated struct Limits: Sendable {
    var entries = 60
    var encoded = 512 << 10
    var scanned: Int64 = 4 << 20
    var farthest: Int64 = 32 << 20
    var row = 32 << 20
    var encodedRow = 1 << 20
    var chunk: Int64 = 256 << 10
  }

  nonisolated struct Rows: Equatable, Sendable {
    var from: Int64
    var upTo: Int64
    var entries: [DeviceChatEntry] = []

    var contents: Contents {
      if entries.contains(where: \.isReadable) { return .readable }
      return entries.contains { $0.kind == .notShown } ? .unreadable : .empty
    }
  }

  nonisolated struct End: Sendable {
    var offset: Int64
    var mark: String?
  }

  nonisolated enum Contents: Equatable, Sendable {
    case empty
    case readable
    case unreadable
  }

  var file: ClaudeConversationFile
  /// What "~/" means in a path.
  var home: String
  var limits = Limits()

  private static let leastMarked: Int64 = 1024

  func end(of size: Int64) -> Int64 {
    var upper = size
    while upper > 0 {
      let lower = max(0, upper - limits.chunk)
      if let last = Self.newlines(in: file.read(lower..<upper)).last { return lower + Int64(last) + 1 }
      upper = lower
    }
    return 0
  }

  func isRowStart(_ offset: Int64) -> Bool {
    offset == 0 || offset > 0 && file.read(offset - 1..<offset) == Data([Self.newline])
  }

  /// A digest of the row that ends here, and of rows before it when it is short. Nil where no row ends.
  func mark(at end: Int64) -> String? {
    guard end > 0, isRowStart(end) else { return nil }
    var backwards = BackwardRows(file: file, end: end, chunk: limits.chunk, longest: 0)
    guard let start = backwards.next()?.offset else { return nil }
    var digest = SHA256()
    var lower = min(start, max(0, end - Self.leastMarked))
    while lower < end {
      let upper = min(end, lower + limits.chunk)
      digest.update(data: file.read(lower..<upper))
      lower = upper
    }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// What `read` finds up to the end of the file's last row, or nil when that row is gone by then: Claude cuts only the
  /// end off its file, so as long as the last row stands, so does every row before it.
  func whileUncut<Found>(_ size: Int64, _ read: (End) -> Found) -> Found? {
    let offset = end(of: size)
    let end = End(offset: offset, mark: mark(at: offset))
    guard offset == 0 || end.mark != nil else { return nil }
    let found = read(end)
    return mark(at: offset) == end.mark ? found : nil
  }

  func rows(before end: Int64, isFirstPage: Bool = false) -> Rows {
    var page = Rows(from: end, upTo: end)
    var backwards = BackwardRows(file: file, end: end, chunk: limits.chunk, longest: limits.row)
    var budget = Budget(limits)
    var older: [[DeviceChatEntry]] = []
    var isEmpty = true
    while let (offset, data) = backwards.next() {
      let entries = read(data, at: offset, &budget)
      page.from = offset
      older.append(entries)
      isEmpty = isEmpty && entries.isEmpty
      let scanned = end - page.from
      let reach = isFirstPage && isEmpty ? limits.farthest : limits.scanned
      if budget.isSpent || scanned >= reach { break }
    }
    page.entries = older.reversed().flatMap { $0 }
    return page
  }

  func contents(of first: Rows) -> Contents {
    first.contents == .unreadable && isReadable(before: first.from) ? .readable : first.contents
  }

  private func isReadable(before end: Int64) -> Bool {
    var backwards = BackwardRows(file: file, end: end, chunk: limits.chunk, longest: limits.row)
    while let (offset, data) = backwards.next() {
      if entries(of: data, at: offset).entries.contains(where: \.isReadable) { return true }
    }
    return false
  }

  func rows(after start: Int64, size: Int64) -> Rows? {
    var page = Rows(from: start, upTo: start)
    var budget = Budget(limits)
    while !budget.isSpent, page.upTo - start < limits.scanned,
      let (data, next) = row(at: page.upTo, size: size)
    {
      page.entries += read(data, at: page.upTo, &budget)
      page.upTo = next
    }
    return page.upTo > start ? page : nil
  }

  func row(at start: Int64, size: Int64) -> (data: Data?, next: Int64)? {
    var held = Data()
    var lower = start
    while lower < size {
      let data = file.read(lower..<min(size, lower + limits.chunk))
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

  private func read(_ data: Data?, at offset: Int64, _ budget: inout Budget) -> [DeviceChatEntry] {
    let row = entries(of: data, at: offset)
    budget.entries -= row.entries.count
    budget.encoded -= row.encoded
    return row.entries
  }

  /// What the chat is sent of a row, and what a request for a file one of them names is checked against.
  func entries(of data: Data?, at offset: Int64) -> (entries: [DeviceChatEntry], encoded: Int) {
    let notShown = ClaudeConversation.notShown(at: offset)
    let entries = data.map { ClaudeConversation.entries(of: $0, at: offset, home: home) } ?? notShown
    let encoded = Self.encodedSize(entries)
    return encoded > limits.encodedRow ? (notShown, Self.encodedSize(notShown)) : (entries, encoded)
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

nonisolated extension DeviceChatEntry {
  fileprivate var isReadable: Bool {
    switch kind {
    case .user, .assistant, .step, .problem: true
    case .result, .compacted, .notShown: false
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
