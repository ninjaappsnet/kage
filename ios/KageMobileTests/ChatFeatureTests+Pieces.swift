import Testing

@testable import KageMobileKit

extension ChatFeatureTests {
  @Test
  func longTextIsDrawnInPartsThatTogetherAreTheText() {
    let lines = (1...50).map { "Line \($0) \(String(repeating: "x", count: 90))" }
    let text = lines.joined(separator: "\n")
    let pieces = ChatPieces.text(text, longest: 1_000)
    #expect(pieces.count > 4)
    #expect(pieces.allSatisfy { $0.count <= 1_000 })
    #expect(pieces.joined(separator: "\n") == text)
    #expect(ChatPieces.text("short\n\ntext", longest: 1_000) == ["short\n\ntext"])
    let unbroken = String(repeating: "y", count: 2_500)
    #expect(ChatPieces.text(unbroken, longest: 1_000).map(\.count) == [1_000, 1_000, 500])
  }

  @Test
  func codeIsDrawnInPartsAndALineTooLongToDrawGoesOnInTheNext() {
    let code = (1...130).map(String.init).joined(separator: "\n")
    let pieces = ChatPieces.code(code, longestLine: 100, linesPerPiece: 60)
    #expect(pieces.map { $0.split(separator: "\n").count } == [60, 60, 10])
    #expect(pieces.joined(separator: "\n") == code)
    #expect(ChatPieces.code("abcdef\n\ng", longestLine: 4) == ["abcd\nef\n\ng"])
  }

  @Test
  func aDiffIsDrawnInRunsOfOneKind() {
    let lines: [DeviceChatDetails.Line] = [
      .same("a"), .same("b"), .removed("old"), .added("new"), .added("long line"), .same("c"),
    ]
    #expect(
      ChatPieces.diff(lines, longestLine: 5) == [
        DiffPiece(kind: .same, lines: ["a", "b"]), DiffPiece(kind: .removed, lines: ["old"]),
        DiffPiece(kind: .added, lines: ["new", "long ", "line"]), DiffPiece(kind: .same, lines: ["c"]),
      ])
    let long = ChatPieces.diff(Array(repeating: .added("x"), count: 130), longestLine: 5, linesPerPiece: 60)
    #expect(long.map(\.lines.count) == [60, 60, 10])
  }

  @Test
  func everyToolHasAReadableName() {
    #expect(ChatTool("Bash") == ChatTool("BashOutput"))
    #expect(ChatTool("mcp__issues__create_issue").title == "issues: create issue")
    #expect(ChatTool("SomethingNew").title == "SomethingNew")
    #expect(ChatTool("mcp__").title == "mcp__")
  }

  @Test
  func whatClaudeAsksIsReadFromTheStepsInput() {
    let input = """
      {"questions": [{"header": "Date", "question": "Today or Monday?", "multiSelect": false,
        "options": [{"label": "Today", "description": "Ships before the weekend"}, {"label": "Monday"}]},
        {"question": "Which name?"}]}
      """
    #expect(
      ChatAsk(tool: "AskUserQuestion", input: input)
        == .questions([
          .init(
            question: "Today or Monday?",
            options: [.init(label: "Today", description: "Ships before the weekend"), .init(label: "Monday")]),
          .init(question: "Which name?"),
        ]))
    #expect(ChatAsk(tool: "ExitPlanMode", input: #"{"plan": "**Plan**\n1. Tag"}"#) == .plan("**Plan**\n1. Tag"))
  }

  @Test(arguments: [
    ("AskUserQuestion", #"{"questions": [{"question": "Today or"#), ("AskUserQuestion", #"{"questions": []}"#),
    ("AskUserQuestion", "{}"), ("ExitPlanMode", "{}"), ("Bash", #"{"plan": "x"}"#),
  ])
  func anInputThatAsksNothingReadableIsLeftAsItIs(tool: String, input: String) {
    #expect(ChatAsk(tool: tool, input: input) == nil)
  }
}
