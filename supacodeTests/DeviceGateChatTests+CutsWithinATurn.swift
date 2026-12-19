import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// A chat whose file Claude changes right before the gate's nth call to the file.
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

  /// Returns whether the gate made that many calls before it had nothing left to do.
  func settles(changedBeforeCall call: Int) -> Bool {
    callsLeft.setValue(call)
    settles()
    defer { callsLeft.setValue(nil) }
    return callsLeft.value.map { $0 <= 0 } ?? false
  }

  /// The gate looks again after a pause, so a change in its last look shows in the one after.
  func settles() {
    turns = 0
    var idleTurns = 0
    while turns < 1000, idleTurns < 2 {
      idleTurns = takesATurn() == .idle ? idleTurns + 1 : 0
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
  /// Rows shorter than what a mark covers, rows longer than that, and rows that take more than one call to read.
  @Test(.timeLimit(.minutes(5)), arguments: DisturbedChat.Start.allCases, DisturbedChat.Change.allCases)
  fileprivate func noRowThatIsCutWhileTheGateReadsStays(
    _ start: DisturbedChat.Start, _ change: DisturbedChat.Change
  ) throws {
    for (rowLength, chunk) in [(0, 256 << 10), (1100, 256 << 10), (0, 50)] {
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
}
