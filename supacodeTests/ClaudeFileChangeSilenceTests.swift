import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated struct ClaudeFileChangeSilenceTests {
  private typealias Silence = ClaudeFileChange.Silence

  private func inAProject(_ look: (ClaudeChangeProject) throws -> Void) throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    try look(project)
  }

  /// The same call with one thing changed, beside the call itself, which does give a change.
  private func message(
    _ expected: ClaudeFileChange.Silence, _ alter: (inout [String: Any], inout [String: Any]) -> Void
  ) throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one\n")
      var input: [String: Any] = ["file_path": path, "old_string": "one", "new_string": "two", "replace_all": false]
      #expect(try project.change(ClaudeChangeProject.message("Edit", input)).problem == nil)
      var message = ClaudeChangeProject.message("Edit", input)
      alter(&message, &input)
      if message["tool_input"] != nil { message["tool_input"] = input }
      #expect(try project.change(message).problem == expected)
    }
  }

  @Test(arguments: ["plan", "acceptEdits", "auto", "bypassPermissions", "dontAsk", "later", "", "Default"])
  func anotherMode(_ mode: String) throws {
    try message(.notTheDefaultMode) { message, _ in message["permission_mode"] = mode }
  }

  @Test func aModeThatIsMissing() throws {
    try message(.notTheDefaultMode) { message, _ in message["permission_mode"] = nil }
  }

  @Test func aModeThatIsNoText() throws {
    try message(.notTheDefaultMode) { message, _ in message["permission_mode"] = 1 }
  }

  @Test func aHelper() throws {
    try message(.helper) { message, _ in message["agent_id"] = "helper" }
    try message(.helper) { message, _ in message["agent_id"] = NSNull() }
  }

  @Test(arguments: ["NotebookEdit", "MultiEdit", "Bash", "ExitPlanMode", "edit", ""])
  func anotherTool(_ tool: String) throws {
    try message(.otherTool) { message, _ in message["tool_name"] = tool }
  }

  @Test func aToolThatIsNoText() throws {
    try message(.unknownMessage) { message, _ in message["tool_name"] = 1 }
  }

  @Test func aMessageKageCannotRead() throws {
    try message(.unknownMessage) { message, _ in message["tool_input"] = nil }
    try inAProject { project in
      for text in ["", "{", "[]", "3"] {
        #expect(project.reader().change(of: Data(text.utf8)).problem == .unknownMessage)
      }
    }
  }

  @Test func aCharacterThatIsHalfOfOne() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one\n")
      let text =
        #"{"tool_name":"Write","permission_mode":"default","tool_input":"#
        + #"{"file_path":"\#(path)","content":"\ud800"}}"#
      #expect(project.reader().change(of: Data(text.replacing(#"\ud800"#, with: "two").utf8)).problem == nil)
      #expect(project.reader().change(of: Data(text.utf8)).problem != nil)
    }
  }

  @Test func aFieldKageDoesNotKnow() throws {
    try message(.unknownField) { _, input in input["note"] = "x" }
    try message(.unknownField) { _, input in input["content"] = "x" }
    try inAProject { project in
      let input: [String: Any] = ["file_path": project.project + "/a.txt", "content": "two\n"]
      let known = try project.change(ClaudeChangeProject.message("Write", input))
      #expect(known.problem == nil)
      for name in ["note", "old_string", "replace_all"] {
        let more = input.merging([name: 1]) { $1 }
        let unknown = try project.change(ClaudeChangeProject.message("Write", more))
        #expect(unknown.problem == .unknownField, "\(name)")
      }
    }
  }

  @Test func aMissingReplaceAllCountsAsFalse() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one one\n")
      func edit(_ old: String) throws -> ClaudeChangeProject.Outcome {
        try project.change(
          ClaudeChangeProject.message("Edit", ["file_path": path, "old_string": old, "new_string": "two"]))
      }
      let (repeated, single) = (try edit("one"), try edit("one one"))
      #expect(repeated.problem == .oldTextRepeated)
      #expect(single.problem == nil)
    }
  }

  @Test func aFieldThatIsMissing() throws {
    for name in ["file_path", "old_string", "new_string"] {
      try message(.unknownField) { _, input in input[name] = nil }
    }
  }

  @Test func aFieldWithAnotherKindOfValue() throws {
    for name in ["file_path", "old_string", "new_string"] {
      try message(.unknownField) { _, input in input[name] = 1 }
      try message(.unknownField) { _, input in input[name] = NSNull() }
    }
    for value in [1, 0, "true", NSNull()] as [Any] {
      try message(.unknownField) { _, input in input["replace_all"] = value }
    }
  }

  @Test func aPlaceOutsideTheProject() throws {
    try inAProject { project in
      let beside = try project.scratch.makeFile("home/project-two/a.txt", contents: "one\n")
      #expect(try project.write(beside, "two\n").problem == .outsideTheProject)
      #expect(try project.write(project.home + "/a.txt", "two\n").problem == .outsideTheProject)
      #expect(try project.write("a.txt", "two\n").problem == .outsideTheProject)
      #expect(try project.write(project.project, "two\n").problem == .outsideTheProject)
      #expect(try project.write("", "two\n").problem == .outsideTheProject)
    }
  }

  @Test func theFolderInClaudesMessageDecidesNothing() throws {
    try inAProject { project in
      let other = try project.scratch.makeFile("home/other/a.txt", contents: "one\n")
      var message = ClaudeChangeProject.message("Write", ["file_path": other, "content": "two\n"])
      message["cwd"] = project.home + "/other"
      #expect(try project.change(message).problem == .outsideTheProject)
      #expect(try project.change(message, project: project.home + "/other").problem == nil)
    }
  }

  @Test(arguments: [
    ".env", ".gitignore", ".github/workflows/x.yml", "a/.hidden/b.txt", "a/.b", ".claude/settings.json",
  ])
  func aNameThatBeginsWithADot(_ name: String) throws {
    try inAProject { project in
      let path = try project.put(name, "one\n")
      #expect(try project.write(path, "two\n").problem == .hiddenName)
      #expect(try project.edit(path, "one", "two").problem == .hiddenName)
    }
  }

  @Test func aProjectBelowAHiddenFolderStillWorks() throws {
    try inAProject { project in
      let path = try project.scratch.makeFile("home/.kage/repos/app/a.txt", contents: "one\n")
      let message = ClaudeChangeProject.message("Write", ["file_path": path, "content": "two\n"])
      #expect(try project.change(message, project: project.home + "/.kage/repos/app").problem == nil)
    }
  }

  @Test func aLinkBelowTheProject() throws {
    try inAProject { project in
      let real = try project.put("real/a.txt", "one\n")
      let away = try project.scratch.makeFile("home/away/a.txt", contents: "one\n")
      let links = [
        ("folder", project.project + "/real"), ("file.txt", real), ("out", project.home + "/away"), ("out.txt", away),
        ("nowhere.txt", project.project + "/missing.txt"),
      ]
      for (name, target) in links {
        try FileManager.default.createSymbolicLink(
          atPath: project.project + "/" + name, withDestinationPath: target)
      }
      for name in ["folder/a.txt", "folder/new.txt", "file.txt", "out/a.txt", "out/new.txt", "out.txt", "nowhere.txt"] {
        #expect(try project.write(project.project + "/" + name, "two\n").problem == .link, "\(name)")
      }
    }
  }

  /// Swift takes a slash and a combining accent behind it for one character, the disk doesn't.
  @Test func aNameThatBeginsWithACombiningAccent() throws {
    try inAProject { project in
      try project.put("Folder/a.txt", "one\n")
      try project.scratch.makeDirectory("home/away")
      try FileManager.default.createSymbolicLink(
        atPath: project.project + "/out", withDestinationPath: project.home + "/away")
      let name = "/\u{301}new.txt"
      for (folder, problem) in [("/out", Silence.link), ("/missing", .noFolder), ("/folder", .otherSpelling)] {
        #expect(try project.write(project.project + folder + name, "two\n").problem == problem, "\(folder)")
      }
      #expect(try project.write(project.project + "/Folder" + name, "two\n").problem == nil)
      #expect(try project.write(project.project + name, "two\n").problem == nil)
      #expect(try project.write(project.project + "/.hidden" + name, "two\n").problem == .hiddenName)
    }
  }

  @Test func theProjectItselfMayBeReachedThroughALink() throws {
    try inAProject { project in
      try project.put("a.txt", "one\n")
      let link = project.home + "/linked"
      try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: project.project)
      for path in [link + "/a.txt", project.project + "/a.txt"] {
        let message = ClaudeChangeProject.message("Write", ["file_path": path, "content": "two\n"])
        #expect(try project.change(message, project: link).get().place == project.project + "/a.txt")
      }
    }
  }

  @Test func anotherSpellingThanOnTheDisk() throws {
    try inAProject { project in
      try project.put("Folder/Name.txt", "one\n")
      try project.put("Folder/caf\u{E9}.txt", "one\n")
      let spellings = try ["caf\u{E9}.txt", "cafe\u{301}.txt"].map { name in
        try project.write(project.project + "/Folder/" + name, "two\n").problem
      }
      #expect(spellings.count(where: { $0 == nil }) == 1)
      #expect(spellings.count(where: { $0 == .otherSpelling }) == 1)
      for name in [
        "folder/Name.txt", "Folder/name.txt", "folder/new.txt", "Folder//Name.txt", "Folder/./Name.txt",
        "Folder/../Folder/Name.txt", "Folder/",
      ] {
        #expect(try project.write(project.project + "/" + name, "two\n").problem == .otherSpelling, "\(name)")
      }
    }
  }

  @Test func aFileWithASecondName() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one\n")
      try FileManager.default.linkItem(atPath: path, toPath: project.home + "/second.txt")
      #expect(try project.write(path, "two\n").problem == .secondName)
    }
  }

  @Test func aTabInTheHomeFolderOrAboveIt() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one\n")
      let message = ClaudeChangeProject.message("Write", ["file_path": path, "content": "two\n"])
      for folder in [project.home, project.scratch.path, "/", ""] {
        #expect(try project.change(message, project: folder).problem == .outsideTheProject, "\(folder)")
      }
    }
  }

  @Test func somethingThatIsNoFile() throws {
    try inAProject { project in
      try project.scratch.makeDirectory("home/project/folder")
      #expect(mkfifo(project.project + "/pipe", 0o600) == 0)
      for name in ["folder", "pipe"] {
        #expect(try project.write(project.project + "/" + name, "two\n").problem == .notAFile, "\(name)")
      }
    }
  }

  @Test func aFileKageCannotRead() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one\n")
      try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
      #expect(try project.write(path, "two\n").problem == .unreadable)
    }
  }

  @Test func aNewFileWithoutItsFolder() throws {
    try inAProject { project in
      try project.put("a.txt", "one\n")
      #expect(try project.write(project.project + "/missing/new.txt", "two\n").problem == .noFolder)
      #expect(try project.write(project.project + "/a.txt/new.txt", "two\n").problem == .noFolder)
    }
  }

  @Test func anEditOfAFileThatIsNotThere() throws {
    try inAProject { project in
      let outcome = try project.edit(project.project + "/new.txt", "one", "two")
      #expect(outcome.problem == .noFile)
    }
  }

  @Test func aFileThatIsNoPlainText() throws {
    let files = [
      ("not UTF-8", Data([0x6F, 0x6E, 0x65, 0xFF, 0x0A])), ("half a character", Data([0x6F, 0x6E, 0x65, 0xC3])),
      ("a byte order mark", Data([0xEF, 0xBB, 0xBF]) + Data("one\n".utf8)), ("a NUL", Data("one\0\n".utf8)),
      ("Windows line ends", Data("one\r\ntwo\r\n".utf8)), ("a lone carriage return", Data("one\rtwo\n".utf8)),
    ]
    try inAProject { project in
      for (name, bytes) in files {
        let path = try project.put("a.txt", bytes)
        #expect(try project.edit(path, "one", "two").problem == .notPlainText, "\(name)")
        #expect(try project.write(path, "two\n").problem == .notPlainText, "\(name)")
      }
    }
  }

  @Test func aNewTextThatIsNotPlain() throws {
    let texts = [
      ("Windows line ends", "two\r\n"), ("a lone carriage return", "t\rwo"), ("a NUL", "t\0wo"),
      ("a byte order mark", "\u{FEFF}two"),
    ]
    try inAProject { project in
      let path = try project.put("a.txt", "one\n")
      for (name, text) in texts {
        #expect(try project.edit(path, "one", text).problem == .notPlainText, "\(name)")
        #expect(try project.write(path, text).problem == .notPlainText, "\(name)")
        #expect(try project.write(project.project + "/new.txt", text).problem == .notPlainText, "\(name)")
      }
    }
  }

  @Test func aFileOverOneMegabyte() throws {
    try inAProject { project in
      let most = 1_048_576
      let start = "one\n"
      let path = try project.put("a.txt", start + String(repeating: "x", count: most - start.utf8.count - 1) + "\n")
      #expect(try project.edit(path, "one", "two").problem == .tooLong)
      try project.put("a.txt", "one\n" + String(repeating: "y\n", count: (most - 4) / 2))
      #expect(try project.edit(path, "one", "two").problem == nil)
      #expect(try project.edit(path, "one", "three").problem == .tooLarge)
      #expect(try project.edit(path, "y\n", String(repeating: "z", count: 100_000), all: true).problem == .tooLarge)
      try project.put("a.txt", "one\n" + String(repeating: "y\n", count: most / 2))
      #expect(try project.edit(path, "one", "two").problem == .tooLarge)
      #expect(
        try project.write(project.project + "/new.txt", String(repeating: "x", count: most + 1)).problem == .tooLarge)
    }
  }

  @Test func aKeyIsAKeyHoweverLargeItIs() throws {
    try inAProject { project in
      let most = 1_048_576
      let head = "-----BEGIN OPENSSH PRIVATE KEY-----\n"
      let rest = String(repeating: "y\n", count: most / 2 - 2)
      let path = try project.put("a.txt", head + "one\n" + rest)
      #expect(try project.edit(path, "one", "two").problem == .keyFile)
      #expect(try project.write(path, "two\n").problem == .keyFile)
      try project.put("a.txt", "one\n" + rest)
      #expect(try project.edit(path, "one", "two").problem == nil)
      #expect(try project.edit(path, "one\n", head).problem == .keyFile)
      #expect(try project.edit(path, "y\n", head, all: true).problem == .keyFile)
      #expect(try project.edit(path, "y\n", "yes\n", all: true).problem == .tooLarge)
      #expect(try project.write(project.project + "/new.txt", head + "one\n" + rest).problem == .keyFile)
    }
  }

  @Test func anOldTextThatIsNotThere() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "said \u{201C}yes\u{201D} caf\u{E9}\n")
      for old in ["nowhere", "said \"yes\"", "cafe\u{301}", "said \u{201C}yes\u{201D} caf\u{E9}\n\n"] {
        #expect(try project.edit(path, old, "x").problem == .oldTextMissing, "\(old)")
        #expect(try project.edit(path, old, "x", all: true).problem == .oldTextMissing, "\(old)")
      }
    }
  }

  @Test func anOldTextThatStandsThereMoreOftenThanExpected() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one one\n")
      #expect(try project.edit(path, "one", "two").problem == .oldTextRepeated)
      #expect(try project.edit(path, "one", "two", all: true).get().places == 2)
    }
  }

  @Test func anOldTextThatOverlapsItself() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "aaa\n")
      #expect(try project.edit(path, "aa", "b").problem == .oldTextRepeated)
      #expect(try project.edit(path, "aa", "b", all: true).problem == .oldTextRepeated)
    }
  }

  @Test func anEmptyOldText() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "")
      #expect(try project.edit(path, "", "two").problem == .oldTextEmpty)
      #expect(try project.edit(project.project + "/new.txt", "", "two").problem == .oldTextEmpty)
    }
  }

  @Test func aDeletionThatLeavesOutItsLineEnd() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one\ntwo words\none more\nlast")
      #expect(try project.edit(path, "two words", "").problem == .leavesTheLineEnd)
      #expect(try project.edit(path, " words", "").problem == .leavesTheLineEnd)
      #expect(try project.edit(path, "one", "", all: true).problem == .leavesTheLineEnd)
      let later = try project.put("later.txt", "one two\none\n")
      #expect(try project.edit(later, "one", "", all: true).problem == .leavesTheLineEnd)
      #expect(try project.edit(path, "two words\n", "").problem == nil)
      #expect(try project.edit(path, "two ", "").problem == nil)
      #expect(try project.edit(path, "last", "").problem == nil)
    }
  }

  @Test func aChangeThatChangesNothing() throws {
    try inAProject { project in
      let path = try project.put("a.txt", "one\n")
      #expect(try project.edit(path, "one", "one").problem == .nothingChanges)
      #expect(try project.write(path, "one\n").problem == .nothingChanges)
    }
  }

  @Test func aChangeOverFourHundredLines() throws {
    try inAProject { project in
      let path = project.project + "/new.txt"
      #expect(try project.write(path, String(repeating: "x\n", count: 400)).problem == nil)
      #expect(try project.write(path, String(repeating: "x\n", count: 401)).problem == .tooLong)
      let old = try project.put("a.txt", String(repeating: "x\n", count: 600))
      #expect(try project.edit(old, "x", "y", all: true).problem == .tooLong)
      #expect(try project.write(old, String(repeating: "x\n", count: 201)).problem == .tooLong)
      #expect(try project.write(old, String(repeating: "x\n", count: 210)).problem == nil)
    }
  }

  @Test func aChangeOverThirtyTwoKilobytes() throws {
    try inAProject { project in
      let path = project.project + "/new.txt"
      let room = 32_768 - path.utf8.count
      #expect(try project.write(path, String(repeating: "x", count: room)).problem == nil)
      #expect(try project.write(path, String(repeating: "x", count: room + 1)).problem == .tooLong)
      let old = try project.put("a.txt", String(repeating: "y", count: 40_000) + "\none\n")
      #expect(try project.edit(old, "one", "two").problem == .tooLong)
    }
  }
}
