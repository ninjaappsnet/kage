import Foundation
import Testing

@testable import supacode

nonisolated struct ChatViewer {
  var conversation: String?
  var mark: String?
  var from: Int64 = 0
  var upTo: Int64 = 0
  var entries: [DeviceChatEntry] = []
  var isAsking = false
  var isUnreadable = false
  var problems: [String] = []

  var lastRow: DeviceChatLastRow? {
    guard let conversation, let mark else { return nil }
    return DeviceChatLastRow(conversation: conversation, upTo: upTo, mark: mark)
  }

  mutating func receive(_ frame: DeviceChatFrame) {
    switch frame {
    case .opened(let page):
      if page.conversation == conversation, page.upTo < upTo { problems.append("\(conversation ?? "") shrank") }
      if page.conversation == conversation, page.from <= upTo {
        entries = entries.filter { Self.offset($0) < page.from } + page.entries
        from = min(from, page.from)
      } else {
        (from, entries) = (page.from, page.entries)
      }
      (conversation, upTo, isAsking, isUnreadable) = (page.conversation, page.upTo, false, false)
      mark = page.mark
    case .added(let page):
      if page.conversation != conversation || page.from != upTo || page.upTo <= page.from {
        problems.append("added \(page.from)..\(page.upTo) after \(from)..\(upTo)")
      }
      (upTo, mark) = (page.upTo, page.mark)
      entries += page.entries
    case .older(let page):
      isAsking = false
      guard page.conversation == conversation, page.upTo == from else { return }
      if page.from >= page.upTo { problems.append("an older page that doesn't move") }
      from = page.from
      entries = page.entries + entries
    case .unreadable: self = ChatViewer(isUnreadable: true, problems: problems)
    case .details, .ended, .starting: problems.append("\(frame)")
    }
  }

  private static func offset(_ entry: DeviceChatEntry) -> Int64 {
    ClaudeConversation.Place(entry.id)?.offset ?? -1
  }
}

nonisolated final class FollowedWorld {
  struct Conversation {
    var session: String
    var fixture: ConversationFixture
    var file: ClaudeConversationFile
    var unwritten = Data()
  }

  var conversations: [Conversation] = []
  var current = 0
  var limits: ClaudeConversationReader.Limits
  var follower: DeviceChatFollower
  var viewer = ChatViewer()
  var frames: [DeviceChatFrame] = []
  var random: SeededGenerator
  var written = 0
  var shownFile: ClaudeConversationFile.Identity?
  var shownBytes = Data()
  var timesGoneOn = 0

  init(seed: UInt64) throws {
    random = SeededGenerator(state: seed)
    limits = .init(
      entries: Int.random(in: 1...6, using: &random), encoded: Int.random(in: 100...2000, using: &random),
      scanned: Int64.random(in: 40...1500, using: &random), farthest: 1500)
    follower = DeviceChatFollower(limits: limits)
    try add()
  }

  var place: ClaudeConversationPlace {
    .session(conversations[current].session, conversations[current].file)
  }

  func add() throws {
    let fixture = try ConversationFixture()
    conversations.append(
      Conversation(session: "s\(conversations.count)", fixture: fixture, file: try fixture.open()))
    current = conversations.count - 1
  }

  func row() -> Data {
    written += 1
    return switch Int.random(in: 0..<5, using: &random) {
    case 0: ClaudeRow.bookkeeping
    case 1: ClaudeRow.user("question \(written) é")
    case 2: ClaudeRow.assistant([["type": "hologram", "number": written]])
    default: ClaudeRow.says("answer \(written)")
    }
  }

  func writesSomeBytes() throws {
    if conversations[current].unwritten.isEmpty { conversations[current].unwritten = row() + row() }
    let count = Int.random(in: 1...conversations[current].unwritten.count, using: &random)
    try conversations[current].fixture.append(conversations[current].unwritten.prefix(count))
    conversations[current].unwritten = Data(conversations[current].unwritten.dropFirst(count))
  }

  func cutsTheEndOff() throws {
    let fixture = conversations[current].fixture
    let ends = [0] + WholeConversation.rows(fixture.data).map(\.upTo)
    try fixture.truncate(to: Int(ends.randomElement(using: &random) ?? 0))
    conversations[current].unwritten = Data()
    for _ in 0..<Int.random(in: 0...3, using: &random) { try fixture.append(row()) }
  }

  func replacesTheFile() throws {
    try conversations[current].fixture.replace(with: row())
    conversations[current].file = try conversations[current].fixture.open()
    conversations[current].unwritten = Data()
  }

  func gateTurns() -> DeviceChatFollower.Turn {
    let turn = follower.turn(at: place)
    if case .send(let frame) = turn { frames.append(frame) }
    return turn
  }

  func delivers() {
    guard !frames.isEmpty else { return }
    viewer.receive(frames.removeFirst())
  }

  func asks() {
    guard !viewer.isAsking, viewer.from > 0, let conversation = viewer.conversation else { return }
    viewer.isAsking = true
    follower.receive(.older(conversation: conversation, before: viewer.from))
  }

  func reconnects() {
    follower = DeviceChatFollower(limits: limits, lastRow: viewer.lastRow)
    frames = []
    viewer.isAsking = false
  }

  /// Returns whether the rows shown before stayed, as they must when none of them was cut and the page reaches them.
  func comesBack() -> Bool {
    let before = viewer
    reconnects()
    _ = gateTurns()
    let page = frames.first?.page
    while !frames.isEmpty { delivers() }
    guard before.mark != nil, let page else { return true }
    let now = conversations[current]
    guard shownFile == now.file.identity, shownBytes == now.fixture.data.prefix(Int(before.upTo)) else {
      return page.conversation != before.conversation
    }
    guard page.from <= before.upTo else { return page.conversation == before.conversation }
    timesGoneOn += 1
    return viewer.conversation == before.conversation && viewer.from <= before.from
  }

  func settles() -> Bool {
    for _ in 0..<10_000 {
      let turn = gateTurns()
      while !frames.isEmpty { delivers() }
      if turn == .idle {
        shownFile = conversations[current].file.identity
        shownBytes = conversations[current].fixture.data.prefix(Int(viewer.upTo))
        return true
      }
    }
    return false
  }

  var isCaughtUp: Bool {
    let data = conversations[current].fixture.data
    let kinds = WholeConversation.entries(data).map(\.kind)
    if !kinds.isEmpty, kinds.allSatisfy({ $0 == .notShown }) { return viewer.isUnreadable }
    return viewer.upTo == WholeConversation.end(data) && !viewer.isAsking
      && viewer.conversation?.hasPrefix(conversations[current].session + ":") == true
      && viewer.entries == WholeConversation.entries(data, from: viewer.from)
  }
}

extension DeviceGateChatTests {
  @Test(.timeLimit(.minutes(3)))
  func everySplitOfTheFileIntoWritesShowsEachRowOnce() throws {
    let row = Data(#"{"type":"user","message":{"content":"é"}}"#.utf8) + Data("\n".utf8)
    let data = row + Data("{}\n".utf8) + Data("\n".utf8) + row
    let expected = WholeConversation.entries(data)
    try #require(expected.count == 2)
    let fixture = try ConversationFixture()
    for first in 0...data.count {
      for second in first...data.count {
        try fixture.truncate(to: 0)
        let place = ClaudeConversationPlace.session("s", try fixture.open())
        var follower = DeviceChatFollower()
        var viewer = ChatViewer()
        for piece in [data[..<first], data[first..<second], data[second...]] {
          try fixture.append(Data(piece))
          while case .send(let frame) = follower.turn(at: place) { viewer.receive(frame) }
        }
        try #require(
          viewer.entries == expected && viewer.upTo == Int64(data.count) && viewer.problems.isEmpty,
          "split at \(first) and \(second): \(viewer)")
      }
    }
  }

  @Test(.timeLimit(.minutes(3)))
  func everyOrderOfWritesSwitchesAndRequestsShowsEachRowOnce() throws {
    var kinds: Set<String> = []
    for seed in 0..<600 as Range<UInt64> {
      let world = try FollowedWorld(seed: seed)
      for _ in 0..<60 {
        switch Int.random(in: 0..<20, using: &world.random) {
        case 0..<6: try world.writesSomeBytes()
        case 6..<12: _ = world.gateTurns()
        case 12..<15: world.delivers()
        case 15..<17: world.asks()
        case 17: world.reconnects()
        case 18: if world.conversations.count < 4 { try world.add() }
        default: world.current = Int.random(in: 0..<world.conversations.count, using: &world.random)
        }
        kinds.formUnion(world.frames.map { String("\($0)".prefix { $0 != "(" }) })
        guard let session = world.viewer.conversation?.prefix(while: { $0 != ":" }),
          let shown = world.conversations.first(where: { $0.session == session })
        else { continue }
        let rows = WholeConversation.entries(shown.fixture.data, from: world.viewer.from, upTo: world.viewer.upTo)
        try #require(world.viewer.entries == rows && world.viewer.problems.isEmpty, "seed \(seed): \(world.viewer)")
      }
      let hasSettled = world.settles()
      try #require(hasSettled && world.isCaughtUp, "seed \(seed): \(world.viewer)")
    }
    #expect(kinds == ["opened", "added", "older", "unreadable"])
  }

  @Test(.timeLimit(.minutes(3)))
  func aFileThatIsCutOrReplacedIsShownAnew() throws {
    var timesGoneOn = 0
    for seed in 0..<600 as Range<UInt64> {
      let world = try FollowedWorld(seed: seed)
      for _ in 0..<40 {
        switch Int.random(in: 0..<16, using: &world.random) {
        case 0..<5: try world.writesSomeBytes()
        case 5..<9: _ = world.settles()
        case 9: world.asks()
        case 10..<12: try world.cutsTheEndOff()
        case 12..<15:
          let keeps = world.comesBack()
          try #require(keeps, "seed \(seed): \(world.viewer)")
          _ = world.settles()
        default: try world.replacesTheFile()
        }
        try #require(world.viewer.problems.isEmpty, "seed \(seed): \(world.viewer)")
      }
      let hasSettled = world.settles()
      try #require(hasSettled && world.isCaughtUp, "seed \(seed): \(world.viewer)")
      timesGoneOn += world.timesGoneOn
    }
    #expect(timesGoneOn > 600, "\(timesGoneOn)")
  }

  @Test func aSessionWithoutAFileIsAnEmptyChatUntilItHasOne() throws {
    var follower = DeviceChatFollower()
    #expect(follower.turn(at: .notKnownYet) == .idle)
    follower.receive(.older(conversation: "s", before: 1))
    #expect(follower.turn(at: .notKnownYet) == .ignored && follower.asks.isEmpty)
    let empty = DeviceChatPage(conversation: "s", from: 0, upTo: 0, entries: [])
    #expect(follower.turn(at: .session("s", nil)) == .send(.opened(empty)))
    #expect(follower.turn(at: .session("s", nil)) == .idle)
    let fixture = try ConversationFixture(ClaudeRow.user("first"))
    let turn = follower.turn(at: .session("s", try fixture.open()))
    guard case .send(.opened(let page)) = turn else {
      Issue.record("\(turn)")
      return
    }
    #expect(page.conversation.hasPrefix("s:") && page.entries.count == 1)
  }

  @Test func anUnreadableConversationOpensOnceItCanBeRead() throws {
    let fixture = try ConversationFixture(ClaudeRow.futureMessage())
    var follower = DeviceChatFollower()
    let place = ClaudeConversationPlace.session("s", try fixture.open())
    #expect(follower.turn(at: .unreadable) == .send(.unreadable))
    #expect(follower.turn(at: .unreadable) == .idle)
    #expect(follower.turn(at: place) == .send(.unreadable))
    #expect(follower.turn(at: place) == .idle)
    try fixture.append(ClaudeRow.futureMessage())
    #expect(follower.turn(at: place) == .ignored)
    try fixture.append(ClaudeRow.says("now"))
    guard case .send(.opened(let page)) = follower.turn(at: place) else {
      Issue.record("not opened")
      return
    }
    #expect(page.entries.map(\.kind) == [.notShown, .notShown, .assistant(text: "now")])
  }

  @Test func aDeviceCanOnlyAskAboutRowsOfTheConversationItWasSent() throws {
    let step = ClaudeRow.uses("t1", "Bash", ["command": "ls"])
    let fixture = try ConversationFixture(
      ClaudeRow.user("a"), step, ClaudeRow.returns("t1", "out"),
      ClaudeRow.uses("t9", "Bash", ["command": "hidden"], ["isSidechain": true]))
    let size = fixture.size
    let stepAt = Int64(ClaudeRow.user("a").count)
    let resultAt = stepAt + Int64(step.count)
    let sidechainAt = resultAt + Int64(ClaudeRow.returns("t1", "out").count)
    var follower = DeviceChatFollower()
    let place = ClaudeConversationPlace.session("s", try fixture.open())
    guard case .send(.opened(let page)) = follower.turn(at: place) else {
      Issue.record("not opened")
      return
    }
    try fixture.append(ClaudeRow.says("written after the last page").dropLast())
    func answer(_ ask: DeviceChatAsk) -> DeviceChatFollower.Turn {
      follower.receive(ask)
      return follower.turn(at: place)
    }
    func nothing(_ id: String) -> DeviceChatFollower.Turn {
      .refused(
        .details(
          DeviceChatDetails(
            conversation: page.conversation, toolUseID: id, path: nil, input: "", diff: nil, output: nil, isCut: false))
      )
    }
    for before in [0, -1, 1, stepAt - 1, stepAt + 1, size + 1, size + 10, .max, .min] {
      let nothing = DeviceChatPage(conversation: page.conversation, from: before, upTo: before, entries: [])
      #expect(answer(.older(conversation: page.conversation, before: before)) == .refused(.older(nothing)), "\(before)")
    }
    for conversation in [
      "", "s", "S" + page.conversation.dropFirst(), page.conversation + ":1", "../other", "/etc/passwd",
    ] {
      #expect(answer(.older(conversation: conversation, before: stepAt)) == .ignored, "\(conversation)")
      #expect(
        answer(.details(conversation: conversation, toolUseID: "t1", stepAt: "\(stepAt).0", resultAt: nil)) == .ignored)
    }
    func details(_ id: String, _ step: String, _ result: String? = nil) -> DeviceChatFollower.Turn {
      answer(.details(conversation: page.conversation, toolUseID: id, stepAt: step, resultAt: result))
    }
    for step in [
      "\(stepAt).1", "\(stepAt + 1).0", "0.0", "\(resultAt).0", "\(size).0", "\(Int64.max).0", "x", "",
    ] {
      #expect(details("t1", step) == nothing("t1"), "\(step)")
    }
    for result in ["0.0", "\(stepAt).0", "\(resultAt + 1).0", "\(resultAt).1", "\(size).0", "x"] {
      #expect(details("t1", "\(stepAt).0", result) == nothing("t1"), "\(result)")
    }
    #expect(details("t2", "\(stepAt).0") == nothing("t2"))
    #expect(details("t9", "\(sidechainAt).0") == nothing("t9"))
    guard case .send(.details(let shown)) = details("t1", "\(stepAt).0", "\(resultAt).0") else {
      Issue.record("no details")
      return
    }
    #expect(shown.input == "ls" && shown.output == "out" && shown.conversation == page.conversation)
    guard case .send(.older(let older)) = answer(.older(conversation: page.conversation, before: stepAt)) else {
      Issue.record("no older page")
      return
    }
    #expect(older.from == 0 && older.upTo == stepAt)
  }
}
