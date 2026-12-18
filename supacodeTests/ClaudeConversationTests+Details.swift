import Foundation
import Testing

@testable import supacode

extension ClaudeConversationTests {
  private nonisolated static func details(
    _ step: Data, _ result: Data? = nil, id: String = "t1"
  ) -> DeviceChatDetails? {
    func found(_ row: Data, _ entryID: String) -> ClaudeConversation.Found? {
      ClaudeConversation.Place(entryID).map { ClaudeConversation.Found(row: row.dropLast(), place: $0) }
    }
    guard let shown = found(step, "0.0") else { return nil }
    return ClaudeConversation.details(
      of: id, step: shown, result: result.flatMap { found($0, "500.0") }, in: "c")
  }

  @Test func aCommandAndItsOutputAreReadable() {
    let step = ClaudeRow.uses("t1", "Bash", ["command": "ls\n-l", "description": "List"])
    #expect(
      Self.details(step, ClaudeRow.returns("t1", "a\nb"))
        == DeviceChatDetails(
          conversation: "c", toolUseID: "t1", path: nil, input: "ls\n-l", diff: nil, output: "a\nb", isCut: false))
    #expect(Self.details(step)?.output == nil)
    let blocks: [[String: Any]] = [["type": "text", "text": "a"], ["type": "image", "source": ["data": "AAAA"]]]
    #expect(Self.details(step, ClaudeRow.returns("t1", blocks))?.output == "a\n[image]")
  }

  @Test func otherInputIsPrettyJSON() {
    let details = Self.details(ClaudeRow.uses("t1", "Read", ["file_path": "/a/b", "limit": 5]))
    #expect(details?.input == "{\n  \"file_path\" : \"/a/b\",\n  \"limit\" : 5\n}")
    #expect(details?.path == "/a/b")
  }

  @Test func aChangedFileIsADiffFromTheRecordedChange() {
    let step = ClaudeRow.uses("t1", "Edit", ["file_path": "/a", "old_string": "x", "new_string": "y"])
    let hunks: [[String: Any]] = [
      ["lines": [" one", "-two", "+2", "\\ No newline at end of file"]], ["lines": ["+last"]],
    ]
    let details = Self.details(step, ClaudeRow.returns("t1", "ok", ["toolUseResult": ["structuredPatch": hunks]]))
    #expect(
      details?.diff == [.same("one"), .removed("two"), .added("2"), .same(ClaudeDiff.betweenHunks), .added("last")])
  }

  @Test func withoutARecordedChangeTheDiffComesFromTheInput() {
    let edit: [String: Any] = ["old_string": "a\nb\nc", "new_string": "a\nB\nB2\nc"]
    let changed: [DeviceChatDetails.Line] = [.same("a"), .removed("b"), .added("B"), .added("B2"), .same("c")]
    #expect(Self.details(ClaudeRow.uses("t1", "Edit", edit))?.diff == changed)
    let grown = ["old_string": "a\na", "new_string": "a\na\na"]
    #expect(Self.details(ClaudeRow.uses("t1", "Edit", grown))?.diff == [.same("a"), .same("a"), .added("a")])
    let many = ClaudeRow.uses("t1", "MultiEdit", ["edits": [edit, ["old_string": "x", "new_string": ""]]])
    #expect(Self.details(many)?.diff == changed + [.same(ClaudeDiff.betweenHunks), .removed("x")])
    let write = ClaudeRow.uses("t1", "Write", ["content": "n1\n\nn3\n"])
    #expect(Self.details(write)?.diff == [.added("n1"), .added(""), .added("n3")])
    let empty = ClaudeRow.returns("t1", "ok", ["toolUseResult": ["structuredPatch": [] as [Any]]])
    #expect(Self.details(write, empty)?.diff == [.added("n1"), .added(""), .added("n3")])
    #expect(Self.details(ClaudeRow.uses("t1", "Bash", ["command": "x"]))?.diff == nil)
  }

  @Test func detailsStaySmall() throws {
    let long = String(repeating: "\u{1B}", count: 3 << 20)
    let lines = String(repeating: "\n", count: 3 << 20)
    for content in [long, lines] {
      let step = ClaudeRow.uses("t1", "Write", ["content": content, "file_path": long])
      let details = try #require(Self.details(step, ClaudeRow.returns("t1", content)))
      #expect(details.isCut)
      #expect(details.diff?.isEmpty == false)
      #expect(try DeviceChatWire.line(.details(details)).count < DeviceChatWire.longestLine)
    }
  }

  @Test func onlyTheStepThatIsAskedForAndShownHasDetails() {
    let step = ClaudeRow.uses("t1", "Bash", ["command": "x"])
    #expect(Self.details(step) != nil)
    #expect(Self.details(step, id: "t2") == nil)
    #expect(Self.details(step, ClaudeRow.returns("t2", "other")) == nil)
    #expect(Self.details(step, ClaudeRow.returns("t1", "other", ["hiddenToolUseIds": ["t1"]])) == nil)
    #expect(Self.details(step, ClaudeRow.says("t1")) == nil)
    #expect(Self.details(ClaudeRow.uses("t1", "Bash", ["command": "x"], ["isSidechain": true])) == nil)
    #expect(Self.details(ClaudeRow.returns("t1", "x")) == nil)
    #expect(Self.details(ClaudeRow.future) == nil)
  }

  @Test(arguments: [
    "", "0", "0.", ".0", "-1.0", "0.-1", "+1.0", "01.0", "0.00", "0.0.0", " 0.0", "0.0 ", "x.0",
    "9223372036854775808.0", "0x1.0", "\u{661}.0", "../0.0",
  ])
  func aPlaceIsExactlyWhatAnEntryIsCalled(_ text: String) {
    #expect(ClaudeConversation.Place(text) == nil)
    #expect(ClaudeConversation.Place("12.3") != nil)
  }
}
