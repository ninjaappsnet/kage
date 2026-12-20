import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceNamedFilesTests {
  @Test func aNamedFileAndWhatANamedFolderHoldsCanBeLookedAt() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    try setup.disk.scratch.makeFile("home/work/out/a b.txt", contents: "below")
    let file = try setup.disk.scratch.makeFile("home/work/report.md", contents: "report")
    try setup.names(file)
    #expect(try setup.read(file).text == "report")
    #expect(try setup.stat(file).kind == .file)
    try setup.names(setup.work)
    #expect(try setup.list(setup.work).names == ["out", "report.md"])
    #expect(try setup.list(setup.work, below: "out").names == ["a b.txt"])
    #expect(try setup.read(setup.work, below: "out/a b.txt").text == "below")
    #expect(try setup.stat(setup.work, below: "out").kind == .dir)
    #expect(try setup.read(setup.work, below: "out/a b.txt").isAllowed)
  }

  @Test func whatAStepWroteCanBeLookedAt() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let file = try setup.disk.scratch.makeFile("home/work/plan.md", contents: "plan")
    try setup.conversation.append(ClaudeRow.uses("t1", "Write", ["file_path": file, "content": "plan"]))
    #expect(try setup.read(file).text == "plan")
    try setup.conversation.append(ClaudeRow.uses("t2", "Read", ["file_path": file]))
    #expect(try setup.read(file).isRefused)
  }

  @Test func nothingElseOpensThanWhatThatMessageNames() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let named = try setup.disk.scratch.makeFile("home/work/named.md", contents: "named")
    let other = try setup.disk.scratch.makeFile("home/work/other.md", contents: "SECRET")
    try setup.says("other: \(other)")
    try setup.conversation.append(ClaudeRow.user(other))
    try setup.conversation.append(ClaudeRow.returns("t", other))
    try setup.conversation.append(ClaudeRow.uses("t", "Read", ["file_path": other]))
    try setup.says("named: \(named)")
    let files = try setup.files()
    for path in [
      other, setup.work, named + "/", named + "/.", setup.work + "/./named.md", setup.work + "/../work/named.md",
      named.uppercased(), named + "x", "named.md", "", "/", "/etc/hosts",
      "/System/Volumes/Data" + named,
    ] {
      let answer = NamedAnswer(files.answer(.read(id: 1, try setup.file(path), maxBytes: 100)))
      #expect(answer.isRefused && answer.error == DeviceNamedFiles.notNamed, "\(path)")
    }
    for row in 1...3 {
      let answer = NamedAnswer(files.answer(.read(id: 1, try setup.file(other, row: row), maxBytes: 100)))
      #expect(answer.isRefused, "\(row)")
    }
    #expect(NamedAnswer(files.answer(.read(id: 1, try setup.file(other, row: 0), maxBytes: 100))).text == "SECRET")
  }

  @Test func theEntryHasToBeAMessageOfTheConversation() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let file = try setup.disk.scratch.makeFile("home/work/a.md", contents: "a")
    try setup.says("first")
    try setup.conversation.append(
      ClaudeRow.assistant([["type": "text", "text": "x"], ["type": "text", "text": file]]))
    let start = setup.conversation.size
    var asked = try setup.file(file, block: 1)
    #expect(NamedAnswer(try setup.files().answer(.stat(id: 1, asked))).isAllowed)
    let good = asked.entry
    let offset = try #require(ClaudeConversation.Place(good)).offset
    for entry in [
      "", "x", "0.0", "\(offset).0", "\(offset).2", "\(offset + 1).1", "\(offset - 1).1", "\(start).0", "-1.0",
      "0\(good)", good + " ", good + ".1", "99999999999999999999.0", "9223372036854775807.1", "\(offset)",
    ] {
      asked.entry = entry
      #expect(NamedAnswer(try setup.files().answer(.stat(id: 1, asked))).isRefused, "\(entry)")
    }
    try setup.conversation.append(ClaudeRow.says(file).dropLast())
    asked.entry = "\(start).0"
    #expect(NamedAnswer(try setup.files().answer(.stat(id: 1, asked))).isRefused, "a row that isn't whole yet")
    try setup.conversation.append(Data("\n".utf8))
    #expect(NamedAnswer(try setup.files().answer(.stat(id: 1, asked))).isAllowed)
  }

  @Test func theConversationHasToBeTheOneTheChatShows() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let file = try setup.disk.scratch.makeFile("home/work/a.md", contents: "a")
    try setup.names(file)
    var asked = try setup.file(file)
    let id = asked.conversation
    #expect(id.hasPrefix(FakeClaude.first + ":"))
    let itsFile = id.split(separator: ":").dropLast().joined(separator: ":")
    #expect(id.split(separator: ":").count == 4)
    for same in [id, itsFile + ":" + UUID().uuidString] {
      asked.conversation = same
      #expect(NamedAnswer(try setup.files().answer(.stat(id: 1, asked))).isAllowed, "\(same)")
    }
    for other in [
      "", FakeClaude.first, itsFile, itsFile + ":", itsFile + ":1", id + ":", id + ":1", id + "1", id + " ", " " + id,
      FakeClaude.first + ":" + UUID().uuidString, String(id.dropLast()), id.lowercased(),
      FakeClaude.second + id.dropFirst(FakeClaude.first.count),
    ] {
      asked.conversation = other
      let answer = NamedAnswer(try setup.files().answer(.stat(id: 1, asked)))
      #expect(answer.isRefused && answer.error == DeviceNamedFiles.otherConversation, "\(other)")
    }
    asked.conversation = id
    try setup.conversation.replace(with: setup.conversation.data)
    #expect(NamedAnswer(try setup.files().answer(.stat(id: 1, asked))).isRefused, "another file in its place")
  }

  @Test func aConversationThatHasNoFileYetNamesNothing() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    var files = try setup.files()
    files.conversation = ClaudeOpenConversation(session: FakeClaude.first, file: nil)
    let asked = DeviceNamedFile(conversation: FakeClaude.first, entry: "0.0", path: setup.work)
    #expect(NamedAnswer(files.answer(.stat(id: 1, asked))).error == DeviceNamedFiles.notNamed)
  }

  @Test func theMessageIsReadAgainForEveryRequest() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let file = try setup.disk.scratch.makeFile("home/work/a.md", contents: "a")
    try setup.names(file)
    let files = try setup.files()
    let asked = DeviceNamedFilesRequest.stat(id: 1, try setup.file(file))
    #expect(NamedAnswer(files.answer(asked)).isAllowed)
    let size = Int(setup.conversation.size)
    try setup.conversation.truncate(to: 0)
    #expect(NamedAnswer(files.answer(asked)).isRefused)
    try setup.conversation.append(ClaudeRow.says(String(repeating: "x", count: size)))
    #expect(NamedAnswer(files.answer(asked)).isRefused)
  }

  @Test func nothingOutsideANamedFolderOpensThroughIt() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let outside = try setup.disk.scratch.makeFile("home/other/secret.md", contents: "SECRET")
    try setup.disk.scratch.makeFile("home/work-notes/secret.md", contents: "SECRET")
    try setup.disk.scratch.makeFile("home/work/in/a.md", contents: "inside")
    try setup.disk.link("home/work/file", to: outside)
    try setup.disk.link("home/work/folder", to: setup.home + "/other")
    try setup.disk.link("home/work/in/back", to: "..")
    try setup.disk.link("home/work/gone", to: setup.home + "/other/gone.md")
    try setup.names(setup.work)
    for below in [
      "file", "folder", "folder/secret.md", "../other/secret.md", "in/../../other/secret.md", "..", ".", "", "/",
      outside, "/" + outside, "../work-notes/secret.md", "in/back/../../other/secret.md", "gone", "folder/gone.md",
      "in/../in/a.md", "./in/a.md", "in//a.md", "in/", "in/a\0.md", String(repeating: "a/", count: 4096) + "a",
    ] {
      for answer in try [
        setup.read(setup.work, below: below), setup.list(setup.work, below: below),
        setup.stat(setup.work, below: below),
      ] {
        #expect(answer.isRefused, "\(below.prefix(40))")
        #expect(answer.error == DeviceNamedFiles.closed, "\(below.prefix(40))")
      }
    }
    #expect(try setup.read(setup.work, below: "in/back/in/a.md").text == "inside")
    let gone = try setup.read(setup.work, below: "in/none.md")
    #expect(gone.error?.code == .notFound && gone.isAllowed)
  }

  @Test func whatWasOpenedIsWhatIsLookedAtWhenItsNameChangesHands() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let path = try setup.disk.scratch.makeFile("home/work/a.md", contents: "first")
    try setup.disk.scratch.makeFile("home/work/in/one.md", contents: "1")
    let file = try DeviceOpenFile(path)
    let folder = try DeviceOpenFile(setup.work + "/in")
    for name in ["a.md", "in"] {
      try FileManager.default.moveItem(atPath: setup.work + "/" + name, toPath: setup.work + "/old-" + name)
    }
    try setup.disk.scratch.makeFile("home/work/a.md", contents: "another file")
    try setup.disk.scratch.makeFile("home/work/in/two.md", contents: "2")
    #expect(try file.stat().size == 5)
    #expect(try file.read(maxBytes: 100).data == Data("first".utf8))
    #expect(try folder.list(showHidden: true) { _ in true }.entries.map(\.name) == ["one.md"])
  }

  @Test func aListedLinkThatLeadsOutSaysNothingAboutWhereItLeads() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let outside = try setup.disk.scratch.makeFile("home/other/secret.md", contents: "SECRET")
    try setup.disk.scratch.makeFile("home/work/a.md", contents: "inside")
    try setup.disk.scratch.makeFile("home/work/.env", contents: "TOKEN=1")
    try setup.disk.link("home/work/out", to: outside)
    try setup.disk.link("home/work/in", to: "a.md")
    try setup.disk.link("home/work/key", to: ".env")
    try setup.names(setup.work)
    let entries = try #require(try setup.list(setup.work).entries)
    let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0) })
    #expect(byName["in"]?.targetKind == .file && byName["in"]?.size == 6)
    for (name, kind) in [("out", RemoteFileKind.symlink), ("key", .symlink), (".env", .file)] {
      #expect(byName[name] == .init(name: name, kind: kind, size: 0, mtime: 0, targetKind: nil), "\(name)")
    }
    #expect(try setup.list(setup.work, showHidden: false).names == ["a.md", "in", "key", "out"])
  }

  @Test func aClosedPlaceStaysClosedWhenClaudeNamesItOrAFolderAboveIt() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    for name in [".ssh/config", ".claude/projects/-a/b.jsonl", "Library/a.txt", ".kage/devices.json", ".zshrc"] {
      try setup.disk.scratch.makeFile("home/" + name, contents: "SECRET")
    }
    let above = setup.disk.scratch.path
    for (path, below) in [
      (above, "home/.ssh/config"), (above, "home/work"), (setup.home, "work"), (setup.home, ".ssh/config"),
      (setup.home + "/.ssh", "config"), (setup.home + "/.kage", "devices.json"), (setup.home + "/.kage/repos", "app"),
      (setup.home + "/.claude/projects/-a/b.jsonl", nil), (setup.home + "/Library/a.txt", nil),
      (setup.home + "/.zshrc", nil), (setup.home + "/work/../.zshrc", nil), (setup.home + "/library/a.txt", nil),
      ("~/.ssh/config", nil), ("/System/Volumes/Data" + setup.home + "/.zshrc", nil),
      ("/.nofollow" + setup.home + "/.zshrc", nil), (setup.home + "/.ssh/none", nil), (setup.home + "/.none/a", nil),
    ] as [(String, String?)] {
      try setup.names(path)
      let row = ClaudeRow.says("`\(path)`").dropLast()
      let name = try #require(ClaudeConversation.names(in: row, at: 0, home: setup.home)["0.0"]?.first?.path)
      for answer in try [
        setup.read(name, below: below), setup.list(name, below: below), setup.stat(name, below: below),
      ] {
        #expect(answer.isRefused && answer.error == DeviceNamedFiles.closed, "\(path) \(below ?? "")")
      }
    }
  }

  @Test func aLinkClaudeNamesOpensOnlyWhereItLeads() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let secret = try setup.disk.scratch.makeFile("home/.ssh/config", contents: "SECRET")
    let file = try setup.disk.scratch.makeFile("home/work/a.md", contents: "a")
    try setup.disk.link("home/work/secret", to: secret)
    try setup.disk.link("home/work/home", to: setup.home)
    try setup.disk.link("home/work/missing", to: setup.home + "/.ssh/missing")
    try setup.disk.link("home/work/link", to: file)
    for (link, below) in [("secret", nil), ("home", nil), ("home", "work/a.md"), ("missing", nil)]
      as [(String, String?)]
    {
      try setup.names(setup.work + "/" + link)
      let answer = try setup.read(setup.work + "/" + link, below: below)
      #expect(answer.isRefused && answer.error == DeviceNamedFiles.closed, "\(link)")
    }
    try setup.names(setup.work + "/link")
    #expect(try setup.read(setup.work + "/link").text == "a")
  }

  @Test func keyFilesStayClosedOutsideTheProjects() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let key = "-----BEGIN OPENSSH PRIVATE KEY-----\nSECRET"
    try setup.disk.scratch.makeFile("home/work/.env", contents: "TOKEN=SECRET")
    try setup.disk.scratch.makeFile("home/work/notes.txt", contents: key)
    try setup.disk.scratch.makeFile("home/work/.git/config", contents: "SECRET")
    try setup.disk.link("home/work/innocent.txt", to: ".env")
    try setup.names(setup.work)
    for below in [".env", "notes.txt", ".git", ".git/config", "innocent.txt", "missing.pem"] {
      for answer in try [setup.read(setup.work, below: below), setup.stat(setup.work, below: below)] {
        #expect(answer.isRefused && answer.error == DeviceNamedFiles.closed, "\(below)")
      }
    }
    for name in [".env", "notes.txt", ".git/config"] {
      try setup.names(setup.work + "/" + name)
      #expect(try setup.read(setup.work + "/" + name).isRefused, "\(name)")
    }
  }

  @Test func insideAProjectTodaysRulesHold() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let env = try setup.disk.scratch.makeFile("home/project/.env", contents: "TOKEN=1")
    let git = try setup.disk.scratch.makeFile("home/project/.git/config", contents: "[core]")
    let other = try setup.disk.scratch.makeFile("home/other/a.md", contents: "SECRET")
    try setup.disk.link("home/project/out", to: other)
    for (path, text) in [(env, "TOKEN=1"), (git, "[core]")] {
      try setup.names(path)
      #expect(try setup.read(path).text == text)
    }
    try setup.names(setup.project)
    #expect(try setup.read(setup.project, below: ".env").text == "TOKEN=1")
    #expect(try setup.read(setup.project, below: "out").isRefused)
    #expect(try setup.list(setup.project).names == [".env", ".git", "out"])
    let hidden = try setup.disk.scratch.makeFile("home/.config/nvim/init.lua", contents: "lua")
    try setup.names(hidden)
    #expect(try setup.read(hidden).isRefused)
    var files = try setup.files()
    files.projects = DeviceGateFiles(
      projectRoots: [setup.home + "/.config/nvim"], homes: [setup.home],
      handler: RemoteFileRequestHandler(kageVersion: nil))
    #expect(NamedAnswer(files.answer(.read(id: 1, try setup.file(hidden), maxBytes: 100))).text == "lua")
  }

  @Test func aWorktreeKageMadeOpensAlsoWhenItIsNotInTheList() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let file = try setup.disk.scratch.makeFile("home/.kage/repos/app/fix/a.md", contents: "a")
    try setup.names(file)
    #expect(try setup.read(file).text == "a")
    try setup.names(setup.home + "/.kage/repos/app/fix")
    #expect(try setup.list(setup.home + "/.kage/repos/app/fix").names == ["a.md"])
  }

  @Test func whatIsGoneTooLargeOrNoFileSaysSo() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let gone = setup.work + "/gone/deep/a.md"
    try setup.names(gone)
    let answer = try setup.read(gone)
    #expect(answer.error?.code == .notFound && answer.isAllowed)
    let big = try setup.disk.scratch.makeFile("home/work/big.bin")
    try #require(truncate(big, off_t(DeviceGateFiles.largestFile) + 1) == 0)
    try setup.names(big)
    let large = NamedAnswer(try setup.files().answer(.read(id: 1, try setup.file(big), maxBytes: .max)))
    #expect(large.error?.code == .tooLarge && large.error?.size == DeviceGateFiles.largestFile + 1)
    try setup.names(setup.work)
    #expect(try setup.read(setup.work).error?.code == .badRequest)
    let file = try setup.disk.scratch.makeFile("home/work/a.md", contents: "a")
    try setup.names(file)
    #expect(try setup.list(file).error != nil && setup.list(file).entries == nil)
    let pipe = setup.work + "/pipe"
    try #require(mkfifo(pipe, 0o600) == 0)
    for path in [pipe, "/dev/null", "/dev/fd/0"] {
      try setup.names(path)
      #expect(try setup.read(path).text == nil, "\(path)")
    }
  }

  @Test func nothingCanBeWrittenAndOnlyTheReadingWordsAreKnown() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let file = try setup.disk.scratch.makeFile("home/work/a.md", contents: "a")
    try setup.names(file)
    for operation in [RemoteFileOperation.write, .watch, .gitStatus] {
      let answer = NamedAnswer(
        try setup.files().answer(DeviceNamedFilesRequest(id: 4, operation, try setup.file(file))))
      #expect(answer.isRefused && answer.error == DeviceGateFiles.notAllowed && answer.id == 4)
    }
    #expect(FileManager.default.contents(atPath: file) == Data("a".utf8))
    for operation in [RemoteFileOperation.list, .stat, .read] {
      #expect(NamedAnswer(try setup.files().answer(DeviceNamedFilesRequest(id: 5, operation: operation))).isRefused)
    }
    let hello = NamedAnswer(try setup.files().answer(.hello(id: 6)))
    #expect(hello.isAllowed && hello.error == nil && hello.id == 6)
  }

  @Test func everyNameIsAcceptedAndNothingElseIs() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    var random = SeededGenerator(state: 3)
    let pool = (0..<12).map { setup.work + "/f\($0).md" } + [setup.home + "/.ssh/config", "/etc/hosts", setup.project]
    let marks: [(String) -> String] = [
      { $0 }, { "`\($0)`" }, { "[x](\($0))" }, { "(\($0))," }, { "x\($0)" }, { "http:/\($0)" },
      { "```\ncat \($0)\n```" }, { $0 + ":12" }, { "```\n\($0)\n```" },
    ]
    for _ in 0..<120 {
      let path = { pool.randomElement(using: &random) ?? "" }
      let text = (0..<Int.random(in: 0...4, using: &random))
        .map { _ in (marks.randomElement(using: &random) ?? { $0 })(path()) }.joined(separator: " \n")
      let tool = ["Write", "Edit", "Read", "Bash"].randomElement(using: &random) ?? ""
      let row: Data =
        switch Int.random(in: 0..<5, using: &random) {
        case 0: ClaudeRow.user(text)
        case 1: ClaudeRow.returns("t", text)
        case 2: ClaudeRow.assistant([["type": "text", "text": text]], ["isSidechain": true])
        case 3: ClaudeRow.uses("t", tool, ["file_path": path()])
        default: ClaudeRow.says(text)
        }
      try setup.conversation.append(row)
    }
    let files = try setup.files()
    let (id, sent) = try setup.chat()
    #expect(Set(sent.compactMap(\.names).flatMap { $0 }.map(\.path)).isSubset(of: pool))
    var accepted = 0
    for row in WholeConversation.rows(setup.conversation.data) {
      for entry in [ClaudeConversation.entryID(row.from, 0), ClaudeConversation.entryID(row.from, 1)] {
        let names = sent.first { $0.id == entry }?.names ?? []
        for path in pool {
          let asked = DeviceNamedFile(conversation: id, entry: entry, path: path)
          let isNamed = (try? files.named(by: asked)) != nil
          #expect(isNamed == names.contains { $0.path == path }, "\(entry) \(path)")
          let answer = NamedAnswer(files.answer(.stat(id: 1, asked)))
          #expect((answer.error == DeviceNamedFiles.notNamed) == !isNamed)
          accepted += isNamed ? 1 : 0
        }
      }
    }
    #expect(accepted > 30)
  }

  @Test func aRowTooLargeToBeShownNamesNothing() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let file = try setup.disk.scratch.makeFile("home/work/a.md", contents: "a")
    let long = String(repeating: "x", count: ClaudeConversation.longestText - 1)
    try setup.says("made-up")
    try setup.conversation.append(
      ClaudeRow.assistant([["type": "text", "text": file]] + (0..<20).map { _ in ["type": "text", "text": long] }))
    #expect(try setup.chat().entries.map(\.kind) == [.assistant(text: "made-up"), .notShown])
    #expect(try setup.read(file).error == DeviceNamedFiles.notNamed)
  }

  @Test func theChatSaysWhatAMessageNamesInTheWordsOfClaudeAndAsAWholePath() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    try setup.disk.scratch.makeFile("home/work/a b.md", contents: "a")
    try setup.conversation.append(
      ClaudeRow.assistant(
        [
          ["type": "text", "text": "See `~/work/a b.md`."], ["type": "text", "text": "Nothing."],
          ["type": "tool_use", "id": "t", "name": "Write", "input": ["file_path": "c.md"]],
        ], ["cwd": setup.work]))
    let entries = try setup.chat().entries
    #expect(
      entries.map(\.names) == [
        [ClaudeNamedPath(text: "~/work/a b.md", path: setup.work + "/a b.md")], nil,
        [ClaudeNamedPath(text: "c.md", path: setup.work + "/c.md")],
      ])
    #expect(try setup.read(setup.work + "/a b.md").text == "a")
  }
}

extension DeviceNamedFilesTests {
  @Test(.timeLimit(.minutes(2)), arguments: DeviceAccess.allCases)
  func theGateAnswersAndLogsWithoutWhatItRead(_ access: DeviceAccess) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let file = try host.makeFile("made/report.md", "FILE-SECRET")
    let other = try host.makeFile("made/other.md", "OTHER-SECRET")
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.says("made-up words about \(file)"), to: FakeClaude.first)
    host.lists(claude.pid)
    let chat = try host.chat(device, access)
    defer { chat.stop() }
    #expect(await chat.waits(for: "}\n"))
    let id = try #require(chat.frames.first?.page?.conversation)
    let named = try host.named(device, access)
    defer { named.stop() }
    #expect(try await named.answer(.hello(id: 1))?.isRefused == false)
    let asked = DeviceNamedFile(conversation: id, entry: claude.lastEntry(), path: file)
    #expect(try await named.read(asked)?.text == "FILE-SECRET")
    let refused = DeviceNamedFile(conversation: id, entry: claude.lastEntry(), path: other)
    #expect(try await named.read(refused)?.error == DeviceNamedFiles.notNamed)
    try named.closeInput()
    #expect(await named.exitStatus() == 0)
    let entries = try host.logEntries()
    #expect(entries.contains { $0.event == .action && $0.action == "named read" && $0.target == file })
    #expect(entries.contains { $0.event == .refused && $0.action == "named read" && $0.reason == "unknownTarget" })
    let log = try host.logText()
    for text in ["SECRET", "made-up", "other.md", FakeClaude.first] { #expect(!log.contains(text), "\(text)") }
    #expect(host.queries.value.isEmpty && host.commands.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func everyRequestLooksAgainAtTheTabAndTheProjects() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let file = try host.makeFile("made/.env", "TOKEN")
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.says("`\(file)`"), to: FakeClaude.first)
    host.lists(claude.pid)
    let chat = try host.chat(device)
    defer { chat.stop() }
    #expect(await chat.waits(for: "}\n"))
    let id = try #require(chat.frames.first?.page?.conversation)
    let asked = DeviceNamedFile(conversation: id, entry: claude.lastEntry(), path: file)
    let named = try host.named(device)
    defer { named.stop() }
    #expect(try await named.read(asked)?.error == DeviceNamedFiles.closed)
    let project = host.listed.value.repositories[0].rootPath
    host.listed.withValue {
      $0.repositories[0].rootPath = host.root.appending(path: "made").path(percentEncoded: false)
    }
    #expect(try await named.read(asked)?.text == "TOKEN")
    host.listed.withValue { $0.repositories[0].rootPath = project }
    #expect(try await named.read(asked)?.error == DeviceNamedFiles.closed)
    host.lists(nil)
    #expect(try await named.read(asked)?.error?.code == .permission)
    host.lists(claude.pid)
    claude.end()
    #expect(try await host.eventually { ProcessIdentity.of(claude.pid) == nil })
    #expect(try await named.read(asked)?.error?.code == .permission)
    host.answersSnapshot.setValue(false)
    #expect(try await named.read(asked)?.error?.code == .permission)
    let refusals = try host.logEntries().filter { $0.event == .refused }
    #expect(refusals.count == 5 && refusals.allSatisfy { $0.action == "named read" })
    #expect(refusals.last?.reason == "kageUnreadable")
  }

  @Test(.timeLimit(.minutes(2)))
  func aRequestThatIsNoneEndsTheChannel() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    host.lists(claude.pid)
    let endless = Data(repeating: UInt8(ascii: "x"), count: 2 * DeviceNamedFilesRequest.longestLine)
    for input in [
      Data("cat /etc/passwd\n".utf8), Data(#"{"op":"read"}"#.utf8) + Data("\n".utf8), endless,
      Data(#"{"id":1,"op":"exec"}"#.utf8) + Data("\n".utf8), Data("\n".utf8),
    ] {
      let run = try await host.gate(DeviceGateHost.namedCommand, as: device, .typing, input: input)
      #expect(run.status == 77 && run.output.isEmpty, "\(input.prefix(20)) \(run)")
    }
    let refusals = try host.logEntries().filter { $0.event == .refused }
    #expect(refusals.count == 5 && refusals.allSatisfy { $0.reason == "malformed" && $0.action == "named" })
  }

  @Test(.timeLimit(.minutes(2)))
  func aTabWithoutItsOwnClaudeIsRefused() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let hello = try RemoteFileWire.encodeLine(DeviceNamedFilesRequest.hello(id: 1)) + Data("\n".utf8)
    for session in [DeviceGateHost.session, DeviceGateHost.unlistedSession, DeviceGateHost.stoppedSession] {
      let run = try await host.gate("kage1 named \(session)", as: device, .view, input: hello)
      #expect(run.status == 77 && run.output.isEmpty, "\(run)")
      #expect(run.error.contains(DeviceGateRefusal.unknownTarget.message))
    }
    host.lists(getpid())
    let notClaude = try await host.gate(DeviceGateHost.namedCommand, as: device, .view, input: hello)
    #expect(notClaude.status == 77 && notClaude.output.isEmpty)
    #expect(
      try host.logEntries().filter { $0.event == .refused }.allSatisfy {
        $0.reason == "unknownTarget" && $0.action == "named"
      })
  }
}
