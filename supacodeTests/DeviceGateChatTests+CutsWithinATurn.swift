import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

nonisolated private final class DisturbedChat {
  enum Start: CaseIterable {
    case opens
    case comesBack
    case comesBackAfterANewRow
    case looksForNewRows
    case addsRows
    case canBeReadAgain
    case answersForOlderRows
  }

  enum Change: CaseIterable {
    case lastRowCut
    case allRowsCut
    case lastRowRewritten
    case lastThreeRowsRewritten
    case allRowsRewritten
    case rewrittenAndLonger
    case rowWritten
  }

  let fixture: ConversationFixture
  var viewer = ChatViewer()
  var turns = 0
  private var follower: DeviceChatFollower
  private let limits: ClaudeConversationReader.Limits
  private let callsLeft = LockIsolated<Int?>(nil)
  private let change: Change
  private let file: ClaudeConversationFile

  init(_ start: Start, _ change: Change, rowLength: Int, chunk: Int64) throws {
    let isUnreadable = start == .canBeReadAgain
    let rows =
      isUnreadable ? [ClaudeRow.futureMessage()] : ["one", "two", "six"].map { Self.row($0, rowLength) }
    let fixture = try ConversationFixture(rows.reduce(Data(), +))
    let callsLeft = callsLeft
    self.fixture = fixture
    self.change = change
    limits = .init(entries: 2, chunk: chunk)
    file = try fixture.open {
      let isNow = callsLeft.withValue { left in
        left = left.map { $0 - 1 }
        return left == 0
      }
      if isNow { try? Self.make(change, in: fixture, rowLength) }
    }
    follower = DeviceChatFollower(limits: limits)
    if start == .opens { return }
    if start == .looksForNewRows { takesATurn() } else { settles() }
    switch start {
    case .opens, .looksForNewRows: break
    case .comesBack: comesBack()
    case .comesBackAfterANewRow:
      try fixture.append(Self.row("ten", rowLength))
      comesBack()
    case .addsRows, .canBeReadAgain:
      for text in ["ten", "red", "sky"] { try fixture.append(Self.row(text, rowLength)) }
    case .answersForOlderRows:
      let conversation = try #require(viewer.conversation)
      try #require(viewer.from > 0)
      viewer.isAsking = true
      follower.receive(.older(conversation: conversation, before: viewer.from))
    }
  }

  func comesBack() { follower = DeviceChatFollower(limits: limits, lastRow: viewer.lastRow) }

  func settles(changedBeforeCall call: Int) -> Bool {
    callsLeft.setValue(call)
    settles()
    defer { callsLeft.setValue(nil) }
    return callsLeft.value.map { $0 <= 0 } ?? false
  }

  func settles() {
    turns = 0
    var idleTurnsInARow = 0
    while turns < 1000, idleTurnsInARow < 2 {
      idleTurnsInARow = takesATurn() == .idle ? idleTurnsInARow + 1 : 0
      turns += 1
    }
  }

  @discardableResult
  private func takesATurn() -> DeviceChatFollower.Turn {
    let turn = follower.turn(at: .session("s", file))
    if case .send(let frame) = turn { viewer.receive(frame) }
    if case .refused(let frame) = turn { viewer.receive(frame) }
    return turn
  }

  private static func row(_ text: String, _ length: Int) -> Data {
    ClaudeRow.says(text + String(repeating: "x", count: length))
  }

  private static func make(_ change: Change, in fixture: ConversationFixture, _ rowLength: Int) throws {
    let ends = [0] + WholeConversation.rows(fixture.data).map { Int($0.upTo) }
    let count = ends.count - 1
    let kept =
      switch change {
      case .lastRowCut, .lastRowRewritten: count - 1
      case .lastThreeRowsRewritten: count - 3
      case .allRowsCut, .allRowsRewritten, .rewrittenAndLonger: 0
      case .rowWritten: count
      }
    try fixture.truncate(to: ends[max(0, kept)])
    let rewritten = ["ONE", "TWO", "SIX", "TEN", "RED", "SKY", "FAR"]
    let written: [String] =
      switch change {
      case .lastRowCut, .allRowsCut: []
      case .lastRowRewritten, .lastThreeRowsRewritten, .allRowsRewritten: Array(rewritten[max(0, kept)..<count])
      case .rewrittenAndLonger: rewritten
      case .rowWritten: ["new"]
      }
    for text in written { try fixture.append(row(text, rowLength)) }
  }

  var isCaughtUp: Bool {
    let data = fixture.data
    return viewer.upTo == WholeConversation.end(data) && !viewer.isAsking && viewer.problems.isEmpty
      && !viewer.isUnreadable && viewer.entries == WholeConversation.entries(data, from: viewer.from)
  }
}

extension DeviceGateChatTests {
  @Test(
    .offTheMainThread, .timeLimit(.minutes(5)),
    arguments: DisturbedChat.Start.allCases, DisturbedChat.Change.allCases)
  @concurrent
  nonisolated fileprivate func noRowThatIsCutWhileTheGateReadsStays(
    _ start: DisturbedChat.Start, _ change: DisturbedChat.Change
  ) async throws {
    let rowsShorterThanAMark = (0, 256 << 10)
    let rowsLongerThanAMark = (1100, 256 << 10)
    let rowsOfSeveralCalls = (0, 50)
    for (rowLength, chunk) in [rowsShorterThanAMark, rowsLongerThanAMark, rowsOfSeveralCalls] {
      for call in 1... {
        let chat = try DisturbedChat(start, change, rowLength: rowLength, chunk: Int64(chunk))
        let before = chat.viewer
        guard chat.settles(changedBeforeCall: call) else {
          #expect(call > 4, "the file was never read")
          break
        }
        let when = "rows of \(rowLength) by \(chunk), call \(call)"
        #expect(chat.isCaughtUp, "\(when): shows other rows than the file after \(chat.turns) turns")
        if change == .rowWritten, before.mark != nil {
          #expect(
            chat.viewer.conversation == before.conversation && chat.viewer.from <= before.from,
            "\(when): starts over, nothing was cut")
        }
        let settled = chat.viewer
        chat.comesBack()
        chat.settles()
        #expect(chat.isCaughtUp, "\(when): shows other rows than the file after a drop")
        if settled.mark != nil {
          #expect(chat.viewer.conversation == settled.conversation, "\(when): starts over after a drop")
        }
      }
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [false, true])
  func aFileThatIsNeverLeftAloneIsReadWithPausesUntilTheDeviceLeaves(isAsking: Bool) throws {
    let fixture = try ConversationFixture(ClaudeRow.says("one"))
    let calls = LockIsolated(0)
    let turns = LockIsolated(0)
    let file = try fixture.open {
      let call = calls.withValue { calls in
        calls += 1
        return calls
      }
      guard turns.value < 1000 else { return }
      try? fixture.truncate(to: 0)
      try? fixture.append(ClaudeRow.says("\(1000 + call)"))
    }
    let (requests, frames) = (Pipe(), Pipe())
    if isAsking {
      try requests.fileHandleForWriting.write(
        contentsOf: DeviceChatWire.line(DeviceChatAsk.older(conversation: "s", before: 1)))
    }
    var chat = DeviceChat(
      isRunning: {
        let turn = turns.withValue { turns in
          turns += 1
          return turns
        }
        if turn == 4 { try? requests.fileHandleForWriting.close() }
        return true
      },
      lookup: ClaudeConversationLookup(sessionID: { "s" }, find: { _ in .file(file) }), home: ConversationFixture.home,
      input: requests.fileHandleForReading.fileDescriptor, output: frames.fileHandleForWriting.fileDescriptor,
      refused: {})
    let start = ContinuousClock.now
    #expect(try chat.run() == .left)
    #expect(turns.value == 4)
    #expect(ContinuousClock.now - start >= DeviceChat.pollInterval * 2)
  }
}
