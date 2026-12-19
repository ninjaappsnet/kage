import Foundation
import Testing

@testable import supacode

nonisolated extension ConversationFixture {
  fileprivate func opened(
    _ lastRow: DeviceChatLastRow? = nil, in session: String = "s", entries: Int = 60
  ) throws -> DeviceChatPage {
    var follower = DeviceChatFollower(limits: .init(entries: entries), lastRow: lastRow)
    let turn = follower.turn(at: .session(session, try open()))
    guard case .send(.opened(let page)) = turn else { throw NotOpened(turn: turn) }
    return page
  }

  private struct NotOpened: Error { var turn: DeviceChatFollower.Turn }
}

nonisolated extension DeviceChatPage {
  fileprivate var lastRow: DeviceChatLastRow {
    get throws { DeviceChatLastRow(conversation: conversation, upTo: upTo, mark: try #require(mark)) }
  }
}

extension DeviceGateChatTests {
  private nonisolated static func rows(_ texts: String...) -> [Data] { texts.map(ClaudeRow.says) }

  @Test func aDeviceThatComesBackGoesOnWhereItsLastRowStands() throws {
    let fixture = try ConversationFixture(ClaudeRow.says("one"), ClaudeRow.says("two"))
    let first = try fixture.opened()
    #expect(try fixture.opened(first.lastRow) == first)

    try fixture.append(ClaudeRow.says("three"))
    let second = try fixture.opened(first.lastRow, entries: 1)
    #expect(
      second.conversation == first.conversation && second.from == first.upTo, "the page only touches the last row")
    try fixture.append(ClaudeRow.says("four").dropLast())
    #expect(try fixture.opened(second.lastRow).conversation == first.conversation)
  }

  @Test(arguments: [(new: 59, from: 1), (new: 60, from: 2), (new: 61, from: 3)])
  func aPageOfNewMessagesReachesTheDevicesLastRowAndOneMoreDoesNot(new: Int, from: Int) throws {
    let fixture = try ConversationFixture(ClaudeRow.says("one"), ClaudeRow.says("two"))
    let first = try fixture.opened()
    for number in 1...new { try fixture.append(ClaudeRow.says("new \(number)")) }
    let page = try fixture.opened(first.lastRow)
    #expect(page.conversation == first.conversation && page.entries.count == 60)
    #expect(page.from == WholeConversation.rows(fixture.data)[from].from)
    #expect((page.from <= first.upTo) == (new <= 60))
    var viewer = ChatViewer()
    for opened in [first, page] { viewer.receive(.opened(opened)) }
    #expect(viewer.entries.count == (new <= 60 ? 2 + new : 60))
  }

  @Test func aDeviceThatWasSentNewRowsGoesOnAfterTheLastOfThem() throws {
    let fixture = try ConversationFixture(ClaudeRow.says("one"))
    let place = ClaudeConversationPlace.session("s", try fixture.open())
    var follower = DeviceChatFollower()
    var viewer = ChatViewer()
    for row in Self.rows("two", "three") {
      while case .send(let frame) = follower.turn(at: place) { viewer.receive(frame) }
      try fixture.append(row)
    }
    while case .send(let frame) = follower.turn(at: place) { viewer.receive(frame) }
    #expect(viewer.entries.count == 3)
    #expect(try fixture.opened(viewer.lastRow).conversation == viewer.conversation)
    try fixture.truncate(to: Int(fixture.size) - ClaudeRow.says("three").count)
    try fixture.append(ClaudeRow.says("THREE"))
    #expect(try fixture.opened(viewer.lastRow).conversation != viewer.conversation)
  }

  @Test(arguments: [
    (0, ["ONE", "TWO"]), (1, ["TWO"]), (1, []), (0, []), (0, ["TWO"]), (1, ["TWO", "three"]),
    (0, ["one", "TWO", "three"]),
    (0, ["a row that ends somewhere else"]), (0, ["ONE", "TWO", "three", "four", "five"]),
  ])
  func aDeviceWhoseLastRowWasCutStartsOver(kept: Int, written: [String]) throws {
    let before = Self.rows("one", "two")
    let fixture = try ConversationFixture(before[0], before[1])
    let first = try fixture.opened()
    try fixture.truncate(to: before[..<kept].map(\.count).reduce(0, +))
    for text in written { try fixture.append(ClaudeRow.says(text)) }
    for entries in [1, 2, 60] {
      let page = try fixture.opened(first.lastRow, entries: entries)
      #expect(page.conversation != first.conversation, "\(entries)")
      #expect(page.conversation.hasPrefix("s:"))
    }
  }

  @Test func rowsWrittenAfterACutBeginExactlyWhereTheShownOnesEnd() throws {
    let fixture = try ConversationFixture(ClaudeRow.says("one"))
    let first = try fixture.opened()
    try fixture.truncate(to: 0)
    for row in Self.rows("ONE", "two") { try fixture.append(row) }
    let page = try fixture.opened(first.lastRow, entries: 1)
    try #require(page.from == first.upTo)
    #expect(page.conversation != first.conversation)
  }

  @Test func noTwoGatesNameTwoVersionsOfAFileAlike() throws {
    let fixture = try ConversationFixture(ClaudeRow.says("0"))
    var names: Set<String> = []
    for round in 1...4 {
      let place = ClaudeConversationPlace.session("s", try fixture.open())
      var follower = DeviceChatFollower()
      for text in ["\(round)", "\(round + 4)"] {
        guard case .send(.opened(let page)) = follower.turn(at: place) else {
          Issue.record("not opened")
          return
        }
        #expect(names.insert(page.conversation).inserted)
        try fixture.truncate(to: 0)
        try fixture.append(ClaudeRow.says(text))
      }
    }
  }

  @Test func aCutSeenWhileConnectedDoesNotMakeTheNextConnectionStartOver() throws {
    let fixture = try ConversationFixture(ClaudeRow.says("one"), ClaudeRow.says("two"))
    let place = ClaudeConversationPlace.session("s", try fixture.open())
    var follower = DeviceChatFollower()
    _ = follower.turn(at: place)
    try fixture.truncate(to: ClaudeRow.says("one").count)
    guard case .send(.opened(let page)) = follower.turn(at: place) else {
      Issue.record("not opened")
      return
    }
    #expect(try fixture.opened(page.lastRow).conversation == page.conversation)
  }

  @Test func aLongRowThatDiffersOnlyAtItsBeginningIsAnotherRow() throws {
    let tail = String(repeating: "x", count: 5000)
    let fixture = try ConversationFixture(ClaudeRow.user("A" + tail))
    let place = ClaudeConversationPlace.session("s", try fixture.open())
    var follower = DeviceChatFollower()
    guard case .send(.opened(let first)) = follower.turn(at: place) else {
      Issue.record("not opened")
      return
    }
    try fixture.truncate(to: 0)
    try fixture.append(ClaudeRow.user("B" + tail))
    #expect(try fixture.opened(first.lastRow).conversation != first.conversation)
    guard case .send(.opened(let second)) = follower.turn(at: place) else {
      Issue.record("the cut wasn't noticed while connected")
      return
    }
    #expect(second.conversation != first.conversation)
  }

  @Test func whatADeviceSaysItHadIsCompared() throws {
    let fixture = try ConversationFixture(ClaudeRow.says("one"), ClaudeRow.says("two"))
    let page = try fixture.opened()
    let had = try page.lastRow
    let first = Int64(ClaudeRow.says("one").count)
    for upTo in [1, first - 1, first, first + 1, had.upTo - 1, had.upTo + 1, .max] {
      let moved = DeviceChatLastRow(conversation: had.conversation, upTo: upTo, mark: had.mark)
      #expect(try fixture.opened(moved).conversation != had.conversation, "\(upTo)")
    }
    for mark in ["", String(repeating: "0", count: 64), had.mark.uppercased(), String(had.mark.dropLast())] {
      let other = DeviceChatLastRow(conversation: had.conversation, upTo: had.upTo, mark: mark)
      #expect(try fixture.opened(other).conversation != had.conversation, "\(mark)")
    }
    for conversation in ["s", "", "../other", had.conversation + ":1", "t" + had.conversation.dropFirst()] {
      let other = DeviceChatLastRow(conversation: conversation, upTo: had.upTo, mark: had.mark)
      let opened = try fixture.opened(other).conversation
      #expect(opened != conversation && opened.hasPrefix("s:"), "\(conversation)")
    }
    #expect(try fixture.opened(had, in: "other").conversation.hasPrefix("other:"))
    let same = fixture.data
    try fixture.replace(with: same)
    #expect(try fixture.opened(had).conversation != had.conversation, "another file")
  }

  @Test(.timeLimit(.minutes(2)))
  func theGateGoesOnAfterADropUnlessTheLastRowWasCut() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.says("one"), ClaudeRow.says("two"), to: FakeClaude.first)
    host.lists(claude.pid)

    func opens(_ lastRow: DeviceChatLastRow?) async throws -> DeviceChatPage {
      let chat = try host.chat(device, lastRow: lastRow)
      defer { chat.stop() }
      #expect(await chat.waits { !chat.frames.isEmpty })
      return try #require(chat.frames.first?.page)
    }
    let first = try await opens(nil)
    try claude.write(ClaudeRow.says("three"), to: FakeClaude.first)
    let second = try await opens(first.lastRow)
    #expect(second.conversation == first.conversation && second.entries.count == 3)

    let file = claude.conversation(FakeClaude.first)
    try Data(contentsOf: file).prefix(ClaudeRow.says("one").count).write(to: file)
    try claude.write(ClaudeRow.says("TWO"), ClaudeRow.says("THREE"), to: FakeClaude.first)
    let third = try await opens(second.lastRow)
    #expect(third.conversation != second.conversation)
    #expect(third.entries.map(\.kind) == ["one", "TWO", "THREE"].map { .assistant(text: $0) })
    let log = try host.logText()
    #expect(!log.contains(try second.lastRow.mark) && !log.contains(FakeClaude.first))
  }
}
