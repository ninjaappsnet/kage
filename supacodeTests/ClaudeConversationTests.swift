import Foundation
import Testing

@testable import supacode

nonisolated struct ClaudeConversationTests {
  private static let long = ClaudeConversation.longestText

  @Test func typedTextAndClaudesTextAreMessages() {
    #expect(ClaudeRow.kinds(ClaudeRow.user("hello\n<b>")) == [.user(text: "hello\n<b>", images: 0)])
    #expect(
      ClaudeRow.kinds(ClaudeRow.user([["type": "text", "text": "one"], ["type": "text", "text": "two"]]))
        == [.user(text: "one\n\ntwo", images: 0)])
    #expect(
      ClaudeRow.kinds(ClaudeRow.assistant([["type": "text", "text": "**a**"], ["type": "text", "text": "b"]]))
        == [.assistant(text: "**a**"), .assistant(text: "b")])
    #expect(ClaudeRow.kinds(ClaudeRow.assistant("plain")) == [.assistant(text: "plain")])
    #expect(ClaudeRow.kinds(ClaudeRow.says(" \n")).isEmpty)
    #expect(ClaudeRow.kinds(ClaudeRow.user("hi", ["origin": ["kind": "human"]])) == [.user(text: "hi", images: 0)])
  }

  @Test func anEntryIsNamedAfterItsRowAndBlock() {
    let row = ClaudeRow.assistant([
      ["type": "thinking", "thinking": "t"], ["type": "text", "text": "a"],
      ["type": "tool_use", "id": "t1", "name": "Bash", "input": [:]],
    ])
    #expect(ClaudeRow.entries(row, at: 4096).map(\.id) == ["4096.1", "4096.2"])
  }

  @Test func imagesAreCounted() {
    let image: [String: Any] = ["type": "image", "source": ["type": "base64", "data": "AAAA"]]
    #expect(
      ClaudeRow.kinds(ClaudeRow.user([["type": "text", "text": "look"], image, image]))
        == [.user(text: "look", images: 2)])
    #expect(ClaudeRow.kinds(ClaudeRow.user([image])) == [.user(text: "", images: 1)])
  }

  @Test(arguments: [
    ClaudeRow.bookkeeping, ClaudeRow.future, ClaudeRow.json(["type": "file-history-snapshot"]),
    ClaudeRow.json(["type": "system", "subtype": "turn_duration", "durationMs": 1]),
    ClaudeRow.json(["type": "attachment", "attachment": ["type": "hook_success", "stdout": "x"]]),
    ClaudeRow.user("x", ["isSidechain": true]), ClaudeRow.user("x", ["isMeta": true]),
    ClaudeRow.user("x", ["isVisibleInTranscriptOnly": true]), ClaudeRow.user("x", ["isCompactSummary": true]),
    ClaudeRow.user(5, ["isMeta": true]), ClaudeRow.futureMessage(["isSidechain": true]),
    ClaudeRow.assistant([["type": "text", "text": "x"]], ["isSidechain": true]),
    ClaudeRow.assistant([["type": "thinking", "thinking": "secret"], ["type": "redacted_thinking", "data": "x"]]),
    ClaudeRow.user("x", ["origin": ["kind": "task-notification"]]), ClaudeRow.user("x", ["origin": ["kind": "peer"]]),
    ClaudeRow.user("x", ["origin": [:] as [String: String]]),
    ClaudeRow.user("<task-notification>x"), ClaudeRow.user("<local-command-caveat>x"),
    ClaudeRow.user("<local-command-stdout>x"), ClaudeRow.user("<system-reminder>x"), ClaudeRow.user("<bash-stdout>x"),
    ClaudeRow.user([["type": "text", "text": "\n<system-reminder>x"]]), Data("\n".utf8),
  ])
  func whatIsNotAMessageLeavesNoLine(_ row: Data) {
    #expect(ClaudeRow.entries(row).isEmpty)
    let shown = ClaudeRow.kinds(ClaudeRow.user("shown", ["isMeta": false, "isSidechain": false]))
    #expect(shown == [.user(text: "shown", images: 0)])
  }

  @Test func commandsReadTheWayTheyWereTyped() {
    let command = "<command-message>review</command-message>\n<command-name>/review</command-name>"
    let other = "<command-name>/review</command-name>\n<command-args>\n PR 12 </command-args>"
    #expect(ClaudeRow.kinds(ClaudeRow.user(command)) == [.user(text: "/review", images: 0)])
    #expect(ClaudeRow.kinds(ClaudeRow.user(other)) == [.user(text: "/review PR 12", images: 0)])
    #expect(
      ClaudeRow.kinds(ClaudeRow.user("<bash-input>ls -l</bash-input>")) == [.user(text: "! ls -l", images: 0)])
    #expect(
      ClaudeRow.kinds(ClaudeRow.user("what is <command-name>x</command-name>?"))
        == [.user(text: "what is <command-name>x</command-name>?", images: 0)])
  }

  @Test func aMessageSentWhileClaudeWorkedShowsOnlyWhenAPersonSentIt() {
    #expect(ClaudeRow.kinds(ClaudeRow.queued("also this", origin: "human")) == [.user(text: "also this", images: 0)])
    let blocks: [[String: Any]] = [["type": "text", "text": "see"], ["type": "image"]]
    #expect(ClaudeRow.kinds(ClaudeRow.queued(blocks, origin: "human")) == [.user(text: "see", images: 1)])
    #expect(ClaudeRow.kinds(ClaudeRow.queued("x", origin: "human", isMeta: true)).isEmpty)
    #expect(ClaudeRow.kinds(ClaudeRow.queued("x", origin: "task-notification")).isEmpty)
    #expect(ClaudeRow.kinds(ClaudeRow.queued("x", origin: nil)).isEmpty)
  }

  @Test func aStepIsOneShortLine() {
    func summary(_ input: [String: Any]) -> DeviceChatEntry.Kind? {
      ClaudeRow.kinds(ClaudeRow.uses("t1", "Tool", input)).first
    }
    func step(_ summary: String) -> DeviceChatEntry.Kind { .step(toolUseID: "t1", name: "Tool", summary: summary) }
    let all = [
      "description": "d", "file_path": "f", "command": "c", "pattern": "p", "query": "q", "prompt": "m", "url": "u",
    ]
    var left = all
    for key in ["description", "file_path", "command", "pattern", "query", "prompt", "url"] {
      #expect(summary(left) == step(all[key] ?? ""), "\(key)")
      left[key] = nil
    }
    #expect(summary(["other": "x"]) == step(""))
    #expect(summary(["description": "", "command": "a\n  b\tc"]) == step("a b c"))
    #expect(summary(["command": String(repeating: "é", count: 500)]) == step(String(repeating: "é", count: 200)))
  }

  @Test func stepsInsideAReplStepAreOrdinarySteps() {
    let row = ClaudeRow.uses("t2", "Read", ["file_path": "/a"], ["isVirtual": true])
    #expect(ClaudeRow.kinds(row) == [.step(toolUseID: "t2", name: "Read", summary: "/a")])
    let server = ClaudeRow.assistant([
      ["type": "server_tool_use", "id": "s1", "name": "web_search", "input": ["query": "q"]]
    ])
    #expect(ClaudeRow.kinds(server) == [.step(toolUseID: "s1", name: "web_search", summary: "q")])
  }

  @Test func aResultSaysWhetherItFailedAndWhetherItIsHidden() {
    func result(_ isError: Bool, _ isHidden: Bool) -> [DeviceChatEntry.Kind] {
      [.result(toolUseID: "t1", isError: isError, isHidden: isHidden)]
    }
    #expect(ClaudeRow.kinds(ClaudeRow.returns("t1", "ok")) == result(false, false))
    #expect(ClaudeRow.kinds(ClaudeRow.returns("t1", "no", isError: true)) == result(true, false))
    #expect(ClaudeRow.kinds(ClaudeRow.returns("t1", "ok", ["hiddenToolUseIds": ["t1"]])) == result(false, true))
    #expect(ClaudeRow.kinds(ClaudeRow.returns("t1", "ok", ["hiddenToolUseIds": ["t2"]])) == result(false, false))
    let failed: [String: Any] = ["type": "web_search_tool_result_error", "error_code": "x"]
    let server = ClaudeRow.assistant([["type": "web_search_tool_result", "tool_use_id": "t1", "content": failed]])
    #expect(ClaudeRow.kinds(server) == result(true, false))
  }

  @Test func problemsAndCompactionHaveTheirOwnLines() {
    let error = ClaudeRow.assistant([["type": "text", "text": "API Error: overloaded"]], ["isApiErrorMessage": true])
    #expect(ClaudeRow.kinds(error) == [.problem(text: "API Error: overloaded")])
    #expect(ClaudeRow.kinds(ClaudeRow.json(["type": "system", "subtype": "compact_boundary"])) == [.compacted])
  }

  @Test(arguments: [
    Data("not json at all\n".utf8), Data("[1,2]\n".utf8), Data(#"{"type":"user","mess"#.utf8) + Data("\n".utf8),
    Data((String(repeating: "[", count: 100_000) + "\n").utf8), Data([0xFF, 0xFE, 0x00, 0x0A]),
    ClaudeRow.json(["type": "user"]), ClaudeRow.json(["type": "assistant", "message": "x"]), ClaudeRow.user(5),
    ClaudeRow.assistant(["role": "x"]), ClaudeRow.assistant([["type": "hologram", "data": "x"]]),
    ClaudeRow.assistant([["text": "no type"]]), ClaudeRow.assistant([7]),
    ClaudeRow.assistant([["type": "tool_use", "name": "Bash"]]), ClaudeRow.assistant([["type": "text", "text": 5]]),
    ClaudeRow.user([["type": "tool_result", "content": "x"]]), ClaudeRow.user([["type": "text"]]),
    ClaudeRow.futureMessage(), ClaudeRow.json(["message": ["content": "no type"]]),
    ClaudeRow.assistant([["type": "hologram"]], ["isApiErrorMessage": true]),
  ])
  func whatKageDoesNotUnderstandIsOneLine(_ row: Data) {
    #expect(ClaudeRow.kinds(row) == [.notShown])
  }

  @Test func aBlockKageDoesNotUnderstandLeavesTheOthers() {
    let row = ClaudeRow.assistant([
      ["type": "text", "text": "before"], ["type": "hologram"], ["type": "text", "text": "after"],
    ])
    #expect(ClaudeRow.kinds(row) == [.assistant(text: "before"), .notShown, .assistant(text: "after")])
  }

  @Test func longTextIsCutBetweenCharacters() throws {
    let exact = String(repeating: "a", count: Self.long)
    #expect(
      ClaudeRow.entries(ClaudeRow.says(exact)) == [
        DeviceChatEntry(id: "0.0", kind: .assistant(text: exact), isCut: false)
      ])
    let text = "a" + String(repeating: "é", count: Self.long)
    for row in [ClaudeRow.says(text), ClaudeRow.user(text)] {
      let entry = try #require(ClaudeRow.entries(row).first)
      #expect(entry.isCut)
      let shown: String
      switch entry.kind {
      case .assistant(let text), .user(let text, _): shown = text
      default: shown = ""
      }
      #expect(shown.utf8.count <= Self.long && shown.utf8.count > Self.long - 4)
      #expect(text.hasPrefix(shown))
    }
  }

  @Test func textCutInTheMiddleOfACharacterIsStillShown() {
    func row(_ text: String) -> Data {
      Data((#"{"type":"assistant","message":{"content":[{"type":"text","text":""# + text + #""}]}}"# + "\n").utf8)
    }
    #expect(ClaudeRow.kinds(row(#"a\ud83d"#)) == [.assistant(text: "a\u{FFFD}")])
    #expect(
      ClaudeRow.kinds(row(#"\ude00 \ud83d\ude00 \\ud83d \ud83dx"#)) == [
        .assistant(text: "\u{FFFD} 😀 \\ud83d \u{FFFD}x")
      ])
  }
}
