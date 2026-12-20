import Foundation
import Testing

@testable import supacode

nonisolated struct ClaudeConversationNamesTests {
  static let home = "/Users/ada"
  static let folder = "/Users/ada/app"

  static func names(_ row: Data, _ block: Int = 0) -> [ClaudeNamedPath] {
    ClaudeConversation.names(in: row.dropLast(), at: 0, home: home)[ClaudeConversation.entryID(0, block)] ?? []
  }

  static func said(_ text: String, in folder: String? = folder) -> [ClaudeNamedPath] {
    names(ClaudeRow.assistant([["type": "text", "text": text]], folder.map { ["cwd": $0] } ?? [:]))
  }

  static func paths(_ text: String) -> [String] { said(text).map(\.path) }

  @Test(arguments: [
    ("I wrote /tmp/report.html for you.", ["/tmp/report.html"]),
    ("See /tmp/a.png, /tmp/b.png; and /tmp/c.png!", ["/tmp/a.png", "/tmp/b.png", "/tmp/c.png"]),
    ("(/tmp/a.png)", ["/tmp/a.png"]), ("[/tmp/a.png]", ["/tmp/a.png"]), ("\"/tmp/a.png\"", ["/tmp/a.png"]),
    ("**/tmp/a.png**", ["/tmp/a.png"]), ("_/tmp/a_b.png_", ["/tmp/a_b.png"]), ("</tmp/a.png>", ["/tmp/a.png"]),
    ("Path:/tmp/a.png", ["/tmp/a.png"]), ("/tmp/a (1).png", ["/tmp/a"]), ("/tmp/f(1).png", ["/tmp/f(1).png"]),
    ("/tmp/a.swift:12", ["/tmp/a.swift"]), ("/tmp/a.swift:12:3.", ["/tmp/a.swift"]),
    ("/tmp/a.swift:12-20", ["/tmp/a.swift"]), ("/tmp/a.swift#L12", ["/tmp/a.swift"]),
    ("It's in /tmp/build/", ["/tmp/build"]), ("~/Desktop/shot.png is it", ["/Users/ada/Desktop/shot.png"]),
    ("/tmp/My\\ Report.pdf", ["/tmp/My Report.pdf"]), ("/tmp/a\\_b.md", ["/tmp/a_b.md"]),
    ("/tmp/x/../a/./b//c.md", ["/tmp/a/b/c.md"]), ("/tmp/../../../etc/hosts", ["/etc/hosts"]),
    ("已保存到/tmp/图.png。", ["/tmp/图.png"]), ("- /tmp/a\n- /tmp/b\n", ["/tmp/a", "/tmp/b"]),
    ("file:///tmp/My%20Report.pdf", ["/tmp/My Report.pdf"]), ("file://localhost/tmp/a.md", ["/tmp/a.md"]),
    ("| /tmp/a.md | /tmp/b.md |", ["/tmp/a.md", "/tmp/b.md"]), ("/tmp/a.md and /tmp/a.md", ["/tmp/a.md"]),
    ("# Saved to /tmp/a.md", ["/tmp/a.md"]), ("/tmp/a.md…", ["/tmp/a.md"]), ("“/tmp/a.md”", ["/tmp/a.md"]),
  ])
  func aPathInTheTextIsNamed(_ text: String, _ expected: [String]) { #expect(Self.paths(text) == expected) }

  @Test(arguments: [
    ("`/tmp/a b.png`", ["/tmp/a b.png"]), ("`Sources/a.swift:12`", ["/Users/ada/app/Sources/a.swift"]),
    ("`README.md`", ["/Users/ada/app/README.md"]), ("`./out/x`", ["/Users/ada/app/out/x"]),
    ("`../other/a.md`", ["/Users/ada/other/a.md"]), ("`~/a b/c.md`", ["/Users/ada/a b/c.md"]),
    ("`docs/my plan.md`", ["/Users/ada/app/docs/my plan.md"]), ("`` /tmp/a`b.md ``", ["/tmp/a`b.md"]),
    ("`open /tmp/a.html`", ["/tmp/a.html"]), ("`/bin/cp /tmp/a.md /tmp/b.md`", ["/bin/cp", "/tmp/a.md", "/tmp/b.md"]),
    ("`/usr/bin/swift build --foo`", ["/usr/bin/swift"]), ("`cat /tmp/a.md | wc`", ["/tmp/a.md"]),
    ("[report](/tmp/r.html)", ["/tmp/r.html"]), ("[report](</tmp/my r.html>)", ["/tmp/my r.html"]),
    ("[report](/tmp/my r.html)", ["/tmp/my r.html"]), ("![shot](shots/a.png)", ["/Users/ada/app/shots/a.png"]),
    ("[a](docs/a%20b.md \"Title\")", ["/Users/ada/app/docs/a b.md"]),
    ("[a](docs/a.md#part)", ["/Users/ada/app/docs/a.md"]),
    ("[a](src/a.swift#L3-L9)", ["/Users/ada/app/src/a.swift"]), ("[a](file:///tmp/a.md)", ["/tmp/a.md"]),
    ("[a](/tmp/f(1).png)", ["/tmp/f(1).png"]), ("[a](/tmp/100%.png)", ["/tmp/100%.png"]),
    ("[`src/a.swift`](src/a.swift)", ["/Users/ada/app/src/a.swift"]),
  ])
  func codeAndLinksMayHoldSpacesAndRelativePaths(_ text: String, _ expected: [String]) {
    #expect(Self.paths(text) == expected)
  }

  @Test(arguments: [
    "", "yes and/or no", "1/2 of 3/4", "http://example.com/tmp/a.png", "https://example.com/a/b.md", "//a/b",
    "Sources/a.swift in prose", "README.md in prose", "Run /clear or /compact first", "w/o", "5 km/h", "a ~/ b", "~",
    "`swift build`", "`git checkout feat/x`", "`cat README.md`", "`v2.5.0`", "`foo.bar`", "`x`", "`--a/b`",
    "`https://example.com/a.md`", "[a](https://example.com/a.md)", "[a](mailto:ada@example.com)", "[a](#part)",
    "`@scope/package`", "/tmp/*.png", "/tmp/<name>/a.md", "/tmp/.../a.md", "`$HOME/a.md`", "`/tmp/{a,b}.md`",
    "~ada/a/b.md", "file://example.com/tmp/a.md", "smb://host/tmp/a.md", "[a](javascript:/tmp/a.md)", "/tmp/\u{0}/a/b",
    "http://example.com?x=/tmp/a.md", "http://[::1]/tmp/a.md", "/tmp/a/<name>.md", "/tmp/a/*.png", "/tmp/\u{202E}a/b",
  ])
  func whatIsNoPathIsNotNamed(_ text: String) { #expect(Self.paths(text) == []) }

  @Test func aFencedBlockNamesOnlyALineThatIsAPathAndNothingElse() {
    let fenced = { (body: String) in "Saved:\n```sh\n\(body)\n```\nand /tmp/after.md" }
    #expect(Self.paths(fenced("cat /tmp/a.md\nrm -rf ~/x/y")) == ["/tmp/after.md"])
    #expect(
      Self.paths(fenced("/tmp/a.md\n  ~/b/c.md  \n/bin/ls -l")) == ["/tmp/a.md", "/Users/ada/b/c.md", "/tmp/after.md"])
    #expect(Self.paths(fenced("src/a.swift")) == ["/tmp/after.md"])
    #expect(Self.paths("~~~\ncat /tmp/a.md\n```\n/tmp/b.md\n~~~~\n/tmp/c.md") == ["/tmp/b.md", "/tmp/c.md"])
    #expect(Self.paths("```\ncat /tmp/never-closed.md") == [])
  }

  @Test func whatANameShowsIsWhatClaudeWrote() {
    #expect(
      Self.said("`Sources/a.swift:12`, ~/b/c.md. and [x](docs/a%20b.md)") == [
        ClaudeNamedPath(text: "Sources/a.swift", path: "/Users/ada/app/Sources/a.swift"),
        ClaudeNamedPath(text: "~/b/c.md", path: "/Users/ada/b/c.md"),
        ClaudeNamedPath(text: "docs/a b.md", path: "/Users/ada/app/docs/a b.md"),
      ])
  }

  @Test func aRelativePathNeedsTheFolderClaudeWorkedIn() {
    #expect(Self.said("`src/a.swift` /tmp/a.md", in: nil).map(\.path) == ["/tmp/a.md"])
    #expect(Self.said("`src/a.swift`", in: "relative").isEmpty)
  }

  @Test(arguments: ["Write", "Edit", "MultiEdit"])
  func aStepNamesTheFileItWrote(_ tool: String) {
    let row = ClaudeRow.uses("t1", tool, ["file_path": "/tmp/My Plan (2).md", "content": "/tmp/not-this.md"])
    #expect(Self.names(row) == [ClaudeNamedPath(text: "/tmp/My Plan (2).md", path: "/tmp/My Plan (2).md")])
  }

  @Test func aNotebookStepNamesItsNotebook() {
    let row = ClaudeRow.uses("t1", "NotebookEdit", ["notebook_path": "/tmp/n.ipynb", "file_path": "/tmp/other"])
    #expect(Self.names(row).map(\.path) == ["/tmp/n.ipynb"])
    #expect(Self.names(ClaudeRow.uses("t1", "Write", ["notebook_path": "/tmp/n.ipynb"])).isEmpty)
  }

  @Test(arguments: [
    "Read", "Bash", "Grep", "Glob", "write", "WRITE", "Write ", "Writer", "mcp__files__Write", "Task", "LS", "",
  ])
  func anyOtherStepNamesNothing(_ tool: String) {
    let input = [
      "file_path": "/tmp/a/b.md", "notebook_path": "/tmp/a/c.md", "path": "/tmp/a/d.md", "command": "cat /tmp/a/e.md",
      "description": "Reads /tmp/a/f.md",
    ]
    #expect(Self.names(ClaudeRow.uses("t1", tool, input)).isEmpty)
  }

  @Test func aStepWithoutAUsablePathNamesNothing() {
    for value in ["", "\0", "/tmp/a\0b", "/", "/" + String(repeating: "x", count: 4096)] {
      #expect(Self.names(ClaudeRow.uses("t1", "Write", ["file_path": value])).isEmpty, "\(value.prefix(20))")
    }
    #expect(Self.names(ClaudeRow.uses("t1", "Write", ["file_path": 7])).isEmpty)
    #expect(
      Self.names(ClaudeRow.assistant([["type": "tool_use", "name": "Write", "input": ["file_path": "/tmp/a/b"]]]))
        .isEmpty)
  }

  @Test func onlyWhatTheChatShowsOfClaudeNamesAnything() {
    let text = [["type": "text", "text": "/tmp/secret/a.md"]]
    let write = [["type": "tool_use", "id": "t", "name": "Write", "input": ["file_path": "/tmp/secret/a.md"]]] as [Any]
    for blocks in [text, write] as [[Any]] {
      #expect(Self.names(ClaudeRow.assistant(blocks)).count == 1)
      for flag in ["isSidechain", "isMeta", "isVisibleInTranscriptOnly", "isCompactSummary", "isApiErrorMessage"] {
        #expect(Self.names(ClaudeRow.assistant(blocks, [flag: true])).isEmpty, "\(flag)")
      }
    }
    for row in [
      ClaudeRow.user("/tmp/secret/a.md"), ClaudeRow.user(write), ClaudeRow.returns("t", "/tmp/secret/a.md"),
      ClaudeRow.assistant([["type": "thinking", "thinking": "/tmp/secret/a.md", "text": "/tmp/secret/a.md"]]),
      ClaudeRow.assistant([["type": "redacted_thinking", "data": "/tmp/secret/a.md"]]),
      ClaudeRow.assistant([["type": "web_search_tool_result", "tool_use_id": "t", "content": "/tmp/secret/a.md"]]),
      ClaudeRow.queued("/tmp/secret/a.md", origin: "human"), ClaudeRow.futureMessage(),
      ClaudeRow.json(["type": "summary", "summary": "/tmp/secret/a.md"]),
      ClaudeRow.json(["type": "system", "subtype": "compact_boundary", "content": "/tmp/secret/a.md"]),
      Data("not json /tmp/secret/a.md\n".utf8),
    ] {
      #expect(ClaudeConversation.names(in: row.dropLast(), at: 0, home: Self.home).isEmpty)
    }
  }

  @Test func eachEntryOfARowHasItsOwnNames() {
    let row = ClaudeRow.assistant([
      ["type": "thinking", "thinking": "/tmp/a/hidden"], ["type": "text", "text": "/tmp/a/1"],
      ["type": "tool_use", "id": "t", "name": "Edit", "input": ["file_path": "/tmp/a/2"]],
      ["type": "tool_use", "id": "u", "name": "Read", "input": ["file_path": "/tmp/a/3"]],
    ])
    let names = ClaudeConversation.names(in: row.dropLast(), at: 70, home: Self.home)
    #expect(names.mapValues { $0.map(\.path) } == ["70.1": ["/tmp/a/1"], "70.2": ["/tmp/a/2"]])
    let shown = Set(ClaudeConversation.entries(of: row.dropLast(), at: 70).map(\.id))
    #expect(shown.isSuperset(of: names.keys))
  }

  @Test func aPathTheChatCutIsNotNamed() {
    let filler = String(repeating: "x ", count: ClaudeConversation.longestText / 2 - 14)
    #expect(Self.paths("/tmp/first.md " + filler + "/tmp/cut/here.md more") == ["/tmp/first.md"])
    let exact = String(repeating: "x ", count: ClaudeConversation.longestText / 2 - 5) + "/tmp/a/bc"
    #expect(exact.utf8.count < ClaudeConversation.longestText)
    #expect(Self.paths(exact) == ["/tmp/a/bc"])
    #expect(Self.paths(filler + filler + " /tmp/unseen.md") == [])
    let padding = String(repeating: "x ", count: ClaudeConversation.longestText / 2 - 20)
    for opening in ["[a](/tmp/my big report.md)", "`/tmp/my big report.md`"] {
      #expect(Self.paths(opening + padding + opening) == ["/tmp/my big report.md"])
    }
  }

  @Test func aMessageNamesAtMostFifty() {
    let text = (0..<80).map { "/tmp/many/\($0).md" }.joined(separator: "\n")
    #expect(Self.paths(text) == (0..<50).map { "/tmp/many/\($0).md" })
    let long = "/tmp/" + String(repeating: "x", count: ClaudeConversation.longestNamedPath)
    #expect(Self.paths(long + " /tmp/short.md") == ["/tmp/short.md"])
    #expect(Self.paths("~/" + String(repeating: "x", count: ClaudeConversation.longestNamedPath - 3)) == [])
  }

  @Test func whateverIsWrittenEveryNameIsAWholeAbsolutePath() {
    var random = SeededGenerator(state: 20_251_219)
    let parts = [
      "/", "/tmp", "~/", "a.md", "..", ".", " ", "\n", "`", "``", "```\n", "[", "](", ")", "<", ">", ":12", "%20", "%",
      "\\",
      "\"", "#L1", "file://", "http://", "é", "图", "*", "_", "\u{0}", "x/y", "(", "\r\n", "\u{202E}", "👩‍👩‍👧", "\u{301}",
    ]
    for _ in 0..<4000 {
      let text = (0..<Int.random(in: 1...24, using: &random)).map { _ in parts.randomElement(using: &random) ?? "" }
        .joined()
      let names = Self.said(text)
      #expect(names == Self.said(text))
      #expect(names.count <= ClaudeConversation.mostNames && Set(names.map(\.path)).count == names.count)
      for name in names {
        let components = name.path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        #expect(components.first?.isEmpty == true && components.count > 2, "\(text.debugDescription)")
        let skipped = components.dropFirst().filter { ["", ".", ".."].contains(String($0)) }
        #expect(skipped.isEmpty, "\(text.debugDescription) \(name)")
        #expect(!name.path.unicodeScalars.contains { $0.value < 32 } && !name.text.isEmpty)
      }
    }
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: ["[", "](", "`a", "[](", "/a", "~/", "`` `", "\\", "[](/a", "```\n", "/tmp/(", "file://"])
  func aLongMessageOfOnlyOnePieceIsReadAtOnce(_ piece: String) {
    let text = String(repeating: piece, count: ClaudeConversation.longestText / piece.utf8.count)
    let start = ContinuousClock.now
    _ = Self.said(text)
    #expect(ContinuousClock.now - start < .seconds(10))
  }
}
