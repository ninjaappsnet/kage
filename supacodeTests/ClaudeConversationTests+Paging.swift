import Foundation
import Testing

@testable import supacode

extension ClaudeConversationTests {
  private typealias Limits = ClaudeConversationReader.Limits

  private nonisolated static func walk(_ fixture: ConversationFixture, _ limits: Limits, chunk: Int64) throws
    -> [ClaudeConversationReader.Rows]
  {
    let reader = try fixture.reader(limits, chunk: chunk)
    var pages = [reader.rows(before: reader.end(of: fixture.size), isFirstPage: true)]
    while let first = pages.first, first.from > 0 {
      let older = reader.rows(before: first.from)
      try #require(older.upTo == first.from && older.from < older.upTo, "\(older.from)..\(older.upTo)")
      pages.insert(older, at: 0)
    }
    return pages
  }

  private nonisolated static func conversation(_ count: Int, _ random: inout SeededGenerator) -> Data {
    (0..<count).reduce(into: Data()) { data, index in
      let text = String(repeating: "é\n", count: Int.random(in: 0...60, using: &random))
      switch Int.random(in: 0..<7, using: &random) {
      case 0: data += ClaudeRow.user("\(index) " + text)
      case 1: data += ClaudeRow.says("\(index) " + text)
      case 2: data += ClaudeRow.uses("t\(index)", "Bash", ["command": text])
      case 3: data += ClaudeRow.returns("t\(index - 1)", text)
      case 4: data += ClaudeRow.bookkeeping
      case 5: data += Data("\n".utf8)
      default: data += Data("broken\n".utf8)
      }
    }
  }

  @Test func thePagesOfAFileHoldEveryRowOnceAndInOrder() throws {
    for seed in 0..<60 as Range<UInt64> {
      var random = SeededGenerator(state: seed)
      let data = Self.conversation(Int.random(in: 1...80, using: &random), &random)
      let fixture = try ConversationFixture(data)
      let limits = Limits(
        entries: Int.random(in: 1...12, using: &random), encoded: Int.random(in: 1...4000, using: &random),
        scanned: Int64.random(in: 1...5000, using: &random), farthest: 6000)
      let pages = try Self.walk(fixture, limits, chunk: Int64.random(in: 1...700, using: &random))
      #expect(pages.first?.from == 0 && pages.last?.upTo == Int64(data.count), "seed \(seed)")
      #expect(pages.flatMap(\.entries) == WholeConversation.entries(data), "seed \(seed)")
      for page in pages { #expect(page.entries == WholeConversation.entries(data, from: page.from, upTo: page.upTo)) }
    }
  }

  @Test func theFirstPageHoldsTheLatestMessages() throws {
    let rows = (0..<200).map { ClaudeRow.says("message \($0)") }
    let reader = try ConversationFixture(rows.reduce(Data(), +)).reader()
    let page = reader.rows(before: reader.end(of: Int64(rows.map(\.count).reduce(0, +))), isFirstPage: true)
    #expect(page.entries.map(\.kind) == (140..<200).map { .assistant(text: "message \($0)") })
  }

  @Test func aPageStaysSmallHoweverLongTheMessagesAre() throws {
    let text = String(repeating: "x", count: 60 << 10)
    let fixture = try ConversationFixture((0..<40).map { _ in ClaudeRow.says(text) }.reduce(Data(), +))
    let pages = try Self.walk(fixture, Limits(), chunk: 256 << 10)
    #expect(pages.count > 3)
    #expect(pages.flatMap(\.entries).count == 40)
    for page in pages {
      let wire = DeviceChatPage(conversation: "c", from: page.from, upTo: page.upTo, entries: page.entries)
      #expect(try DeviceChatWire.line(.older(wire)).count < 700 << 10)
    }
  }

  @Test func aStretchWithoutMessagesIsAnEmptyPageThatMovesOn() throws {
    let filler = (0..<100).map { _ in ClaudeRow.bookkeeping }.reduce(Data(), +)
    let fixture = try ConversationFixture(ClaudeRow.user("first"), filler, ClaudeRow.says("last"))
    let pages = try Self.walk(fixture, Limits(scanned: 1000), chunk: 100)
    #expect(pages.contains { $0.entries.isEmpty })
    #expect(pages.flatMap(\.entries).map(\.kind) == [.user(text: "first", images: 0), .assistant(text: "last")])
  }

  @Test func theFirstPageLooksFurtherBackUntilItFindsAMessage() throws {
    let filler = (0..<100).map { _ in ClaudeRow.bookkeeping }.reduce(Data(), +)
    let fixture = try ConversationFixture(ClaudeRow.user("first"), filler)
    let near = try fixture.reader(Limits(scanned: 100, farthest: 300))
    #expect(near.rows(before: fixture.size, isFirstPage: true).entries.isEmpty)
    let far = try fixture.reader(Limits(scanned: 100, farthest: 1 << 20))
    #expect(far.rows(before: fixture.size, isFirstPage: true).entries.map(\.kind) == [.user(text: "first", images: 0)])
  }

  @Test func aRowThatIsStillBeingWrittenIsNotRead() throws {
    let last = ClaudeRow.says("second")
    let fixture = try ConversationFixture(ClaudeRow.says("first"))
    let end = fixture.size
    let reader = try fixture.reader(chunk: 7)
    for byte in last.dropLast() {
      try fixture.append(Data([byte]))
      #expect(reader.end(of: fixture.size) == end)
      #expect(reader.rows(after: end, size: fixture.size) == nil)
    }
    try fixture.append(Data("\n".utf8))
    let rows = try #require(reader.rows(after: end, size: fixture.size))
    #expect(rows.from == end && rows.upTo == fixture.size)
    #expect(rows.entries.map(\.kind) == [.assistant(text: "second")])
  }

  @Test func aMarkTellsTheRowThatEndsAtAPlaceFromAnyOther() throws {
    let filler = String(repeating: "x", count: 3000)
    let rows = [ClaudeRow.says("one"), ClaudeRow.says("two"), ClaudeRow.says(filler), ClaudeRow.says("last")]
    let fixture = try ConversationFixture(rows[0], rows[1], rows[2], rows[3])
    let reader = try fixture.reader(chunk: 100)
    let ends = rows.indices.map { Int64(rows[...$0].map(\.count).reduce(0, +)) }
    let marks = try ends.map { try #require(reader.mark(at: $0)) }
    #expect(Set(marks).count == 4)
    #expect(marks.allSatisfy { $0.count == 64 && $0.allSatisfy { $0.isHexDigit && !$0.isUppercase } })
    #expect(try ends.map { try fixture.reader(chunk: 1 << 20).mark(at: $0) } == marks)
    for end in [0, -1, 1, ends[0] - 1, ends[0] + 1, ends[3] + 1, .max, .min] { #expect(reader.mark(at: end) == nil) }

    func mark(_ rows: Data...) throws -> String? {
      let data = rows.reduce(Data(), +)
      return try ConversationFixture(data).reader().mark(at: Int64(data.count))
    }
    #expect(try mark(rows[0], rows[1]) == marks[1])
    #expect(try mark(ClaudeRow.says("ONE"), rows[1]) != marks[1], "a short row alone says too little")
    #expect(try mark(ClaudeRow.says("ONE"), rows[1], rows[2]) == marks[2], "a long row says enough")
    #expect(try mark(rows[0], rows[1], ClaudeRow.says("y" + filler.dropFirst())) != marks[2])
  }

  @Test func newRowsComeInPiecesWithoutAGap() throws {
    var random = SeededGenerator(state: 7)
    let data = Self.conversation(90, &random)
    let fixture = try ConversationFixture(data)
    let reader = try fixture.reader(Limits(entries: 5), chunk: 50)
    var upTo: Int64 = 0
    var entries: [DeviceChatEntry] = []
    while let rows = reader.rows(after: upTo, size: fixture.size) {
      try #require(rows.from == upTo && rows.upTo > upTo)
      upTo = rows.upTo
      entries += rows.entries
    }
    #expect(upTo == fixture.size)
    #expect(entries == WholeConversation.entries(data))
  }

  @Test func aHugeRowIsReadAndATooLongOneIsOneLine() throws {
    let huge = ClaudeRow.returns("t1", String(repeating: "x", count: 9 << 20))
    let fixture = try ConversationFixture(ClaudeRow.says("before"), huge, ClaudeRow.says("after"))
    let shown = try Self.walk(fixture, Limits(), chunk: 256 << 10).flatMap(\.entries).map(\.kind)
    #expect(
      shown == [
        .assistant(text: "before"), .result(toolUseID: "t1", isError: false, isHidden: false),
        .assistant(text: "after"),
      ])

    for (limit, middle) in [
      (huge.count - 1, DeviceChatEntry.Kind.result(toolUseID: "t1", isError: false, isHidden: false)),
      (huge.count - 2, .notShown),
    ] {
      let limits = Limits(row: limit)
      let kinds = try Self.walk(fixture, limits, chunk: 1 << 20).flatMap(\.entries).map(\.kind)
      #expect(kinds == [.assistant(text: "before"), middle, .assistant(text: "after")])
      var forwards: [DeviceChatEntry.Kind] = []
      var upTo: Int64 = 0
      while let rows = try fixture.reader(limits).rows(after: upTo, size: fixture.size) {
        upTo = rows.upTo
        forwards += rows.entries.map(\.kind)
      }
      #expect(forwards == kinds)
    }
  }

  @Test func aRowWithTooMuchToSendIsOneLine() throws {
    let block: [String: Any] = ["type": "text", "text": String(repeating: "\u{1B}", count: 64 << 10)]
    let fixture = try ConversationFixture(
      ClaudeRow.assistant(Array(repeating: block, count: 12)), ClaudeRow.says("next"))
    let kinds = try Self.walk(fixture, Limits(), chunk: 256 << 10).flatMap(\.entries).map(\.kind)
    #expect(kinds == [.notShown, .assistant(text: "next")])
  }

  @Test(arguments: [59, 60, 61, 200])
  func messagesKageCannotReadDoNotHideTheOnesItCan(_ count: Int) throws {
    let strange = (0..<count).map { _ in ClaudeRow.assistant(5) }.reduce(Data(), +)
    let turn = try Self.firstTurn(ClaudeRow.user("question") + ClaudeRow.says("answer") + strange)
    guard case .send(.opened(let page)) = turn else {
      Issue.record("\(count) of them: \(turn)")
      return
    }
    #expect(page.entries.suffix(min(count, 60)).allSatisfy { $0.kind == .notShown })
    #expect(page.from > 0 || page.entries.first?.kind == .user(text: "question", images: 0))
    #expect(try Self.firstTurn(strange) == .send(.unreadable))
  }

  private nonisolated static func firstTurn(
    _ data: Data, limits: ClaudeConversationReader.Limits = .init()
  ) throws -> DeviceChatFollower.Turn {
    var follower = DeviceChatFollower(limits: limits)
    return follower.turn(at: .session("a", try ConversationFixture(data).open()))
  }

  private nonisolated static func opened(_ turn: DeviceChatFollower.Turn) -> [DeviceChatEntry.Kind]? {
    guard case .send(.opened(let page)) = turn else { return nil }
    return page.entries.map(\.kind)
  }

  @Test func aLongStretchKageCannotReadDoesNotHideWhatCameBefore() throws {
    let strange = (0..<100).map { _ in ClaudeRow.assistant(5) }.reduce(Data(), +)
    let turn = try Self.firstTurn(
      ClaudeRow.says("answer") + strange, limits: Limits(entries: 5, farthest: 300))
    #expect(Self.opened(turn) == Array(repeating: .notShown, count: 5))
  }

  @Test(arguments: [
    [], [ClaudeRow.bookkeeping], [ClaudeRow.future], [ClaudeRow.bookkeeping, ClaudeRow.future],
    [ClaudeRow.futureMessage(["isSidechain": true])], [ClaudeRow.user(5, ["isMeta": true])],
  ])
  func aFileWithoutMessagesIsAnEmptyChat(_ rows: [Data]) throws {
    #expect(Self.opened(try Self.firstTurn(rows.reduce(Data(), +))) == [])
  }

  @Test(arguments: [
    [ClaudeRow.futureMessage()], [ClaudeRow.user(5), ClaudeRow.bookkeeping],
    [ClaudeRow.assistant([["type": "hologram"]]), ClaudeRow.assistant([["type": "hologram"]])],
    [ClaudeRow.user("hidden", ["isMeta": true]), ClaudeRow.assistant(5)],
    [ClaudeRow.json(["type": "system", "subtype": "compact_boundary"]), ClaudeRow.assistant(5)],
  ])
  func aConversationWithNothingToReadSaysSo(_ rows: [Data]) throws {
    #expect(try Self.firstTurn(rows.reduce(Data(), +)) == .send(.unreadable))
  }

  @Test func aMessageTypedWhileClaudeWorkedCanBeReadBesideRowsThatCannot() throws {
    let typed = ClaudeRow.queued("also this", origin: "human")
    let shown = DeviceChatEntry.Kind.user(text: "also this", images: 0)
    #expect(Self.opened(try Self.firstTurn(typed + ClaudeRow.assistant(5))) == [shown, .notShown])
    #expect(Self.opened(try Self.firstTurn(ClaudeRow.assistant(5) + typed)) == [.notShown, shown])
  }

  @Test func anEmptyChatThatOnlyGetsRowsKageCannotReadSaysSo() throws {
    let fixture = try ConversationFixture(ClaudeRow.bookkeeping)
    var follower = DeviceChatFollower()
    let place = ClaudeConversationPlace.session("a", try fixture.open())
    #expect(Self.opened(follower.turn(at: place)) == [])
    try fixture.append(ClaudeRow.assistant(5))
    #expect(follower.turn(at: place) == .send(.unreadable))
    try fixture.append(ClaudeRow.says("now"))
    #expect(Self.opened(follower.turn(at: place)) == [.notShown, .assistant(text: "now")])
  }

  @Test func anUnreadableConversationOpensWithTheFirstMessageThatCanBeRead() throws {
    for message in [ClaudeRow.says("now"), ClaudeRow.queued("now", origin: "human")] {
      let fixture = try ConversationFixture(ClaudeRow.assistant(5))
      var follower = DeviceChatFollower()
      let place = ClaudeConversationPlace.session("a", try fixture.open())
      #expect(follower.turn(at: place) == .send(.unreadable))
      try fixture.append(message)
      #expect(Self.opened(follower.turn(at: place))?.count == 2)
    }
  }
}
