import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceNamedFilesSSHTests {
  private struct Phone {
    let server: DeviceGateSSHServer
    let claude: FakeClaude
    let named: DeviceGateStream
    var conversation: String

    var host: DeviceGateHost { server.host }

    func stop() {
      named.stop()
      server.stop()
    }

    func file(_ path: String, below: String? = nil, entry: String? = nil) -> DeviceNamedFile {
      DeviceNamedFile(
        conversation: conversation, entry: entry ?? claude.lastEntry(), path: path, below: below)
    }

    func says(_ path: String) throws { try claude.write(ClaudeRow.says("`\(path)`"), to: FakeClaude.first) }

    func text(_ path: String, below: String? = nil, entry: String? = nil) async throws -> String? {
      try await named.read(file(path, below: below, entry: entry))?.text
    }

    /// Whether neither reading, nor listing, nor asking about it gets anything but a refusal.
    func isRefused(_ path: String, below: String? = nil, entry: String? = nil) async throws -> Bool {
      let asked = file(path, below: below, entry: entry)
      let answers = [
        try await named.read(asked), try await named.list(asked), try await named.answer(.stat(id: 9, asked)),
      ]
      return answers.allSatisfy {
        $0?.error?.code == .permission && $0?.text == nil && $0?.entries == nil && $0?.kind == nil
      }
    }
  }

  private static func ssh(_ server: DeviceGateSSHServer, _ access: DeviceAccess, _ command: String) throws
    -> DeviceGateStream
  {
    try DeviceGateStream(
      DeviceGateSSHServer.ssh, server.arguments(access, ["-T"]) + ["127.0.0.1", command],
      environment: server.host.processEnvironment(), lifetime: 120)
  }

  private static func shownConversation(_ server: DeviceGateSSHServer) async throws -> String {
    let chat = try ssh(server, .view, "kage1 chat \(DeviceGateHost.session)")
    defer { chat.stop() }
    #expect(await chat.waits(for: "}\n"))
    return try #require(chat.frames.first?.page?.conversation)
  }

  private func phone(
    _ access: DeviceAccess = .view, account: String? = nil, environment: [String: String] = [:]
  ) async throws -> Phone {
    let server = try await DeviceGateSSHServer.start()
    let claude = try await FakeClaude.start(
      in: server.host, folder: account.map { server.host.root.appending(path: $0, directoryHint: .isDirectory) },
      environment: environment)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.user("made-up question"), to: FakeClaude.first)
    server.host.lists(claude.pid)
    let conversation = try await Self.shownConversation(server)
    let named = try Self.ssh(server, access, DeviceGateHost.namedCommand)
    return Phone(server: server, claude: claude, named: named, conversation: conversation)
  }

  @Test(.timeLimit(.minutes(3)), arguments: DeviceAccess.allCases)
  func thePhoneLooksAtWhatClaudeNames(_ access: DeviceAccess) async throws {
    let phone = try await phone(access)
    defer { phone.stop() }
    let report = try phone.host.makeFile("made/report.md", "report")
    let below = try phone.host.makeFile("made/out/my shot.txt", "shot")
    try phone.says(report)
    let first = phone.claude.lastEntry()
    #expect(try await phone.text(report) == "report")
    #expect(try await phone.isRefused(below))
    let folder = phone.host.root.appending(path: "made").path(percentEncoded: false)
    try phone.says(folder)
    #expect(try await phone.named.list(phone.file(folder))?.names == ["out", "report.md"])
    #expect(try await phone.named.list(phone.file(folder, below: "out"))?.names == ["my shot.txt"])
    #expect(try await phone.text(folder, below: "out/my shot.txt") == "shot")
    #expect(try await phone.text(report, entry: first) == "report")
    let write = DeviceNamedFilesRequest(id: 7, .write, phone.file(folder, below: "report.md"))
    #expect(try await phone.named.answer(write)?.error == DeviceGateFiles.notAllowed)
    #expect(FileManager.default.contents(atPath: report) == Data("report".utf8))
    try phone.named.closeInput()
    #expect(await phone.named.exitStatus() == 0)
  }

  @Test(.timeLimit(.minutes(3)), arguments: [nil, "account"])
  func noOtherConversationCanBeRead(_ account: String?) async throws {
    let phone = try await phone(account: account)
    defer { phone.stop() }
    try phone.claude.write(ClaudeRow.says("SECRET"), to: FakeClaude.second)
    let transcript = phone.claude.conversation(FakeClaude.second).path(percentEncoded: false)
    let projects = phone.claude.folder.appending(path: "projects").path(percentEncoded: false)
    let work = phone.host.root.appending(path: "work").path(percentEncoded: false)
    let ordinary = try phone.host.makeFile("work/a.md", "ordinary")
    let copies = try ["backup/.claude/projects/-a/b.jsonl", "backup/claude-accounts/w/projects/-a/b.jsonl"].map {
      try phone.host.makeFile($0, "SECRET")
    }
    for (link, target) in [("chat.txt", transcript), ("chats", projects), ("up", "..")] {
      try FileManager.default.createSymbolicLink(atPath: work + "/" + link, withDestinationPath: target)
    }
    try phone.says(ordinary)
    #expect(try await phone.text(ordinary) == "ordinary")
    let name = FakeClaude.second + ".jsonl"
    let config = phone.claude.folder.path(percentEncoded: false)
    for path in [
      transcript, projects, config, work + "/chat.txt", work + "/chats", work + "/chats/-tmp-project/" + name,
      work + "/../" + transcript.dropFirst(phone.host.root.path(percentEncoded: false).count),
      "/private" + transcript, "/System/Volumes/Data/private" + transcript, "/.nofollow/private" + transcript,
      transcript.replacing("projects", with: "PROJECTS"), transcript.replacing("jsonl", with: "JSONL"),
      phone.claude.conversation(FakeClaude.first).path(percentEncoded: false), config + "/sessions",
    ] + copies {
      try phone.says(path)
      let row = ClaudeRow.says("`\(path)`").dropLast()
      let named = try #require(ClaudeConversation.names(in: row, at: 0, home: "/none")["0.0"]?.first?.path)
      #expect(try await phone.isRefused(named), "\(path)")
      #expect(try await phone.named.read(phone.file(named))?.error == DeviceNamedFiles.closed, "\(path)")
    }
    try phone.says(work)
    for below in [
      "chat.txt", "chats", "chats/-tmp-project", "chats/-tmp-project/" + name, "../", "..",
      "up/" + transcript.dropFirst(phone.host.root.path(percentEncoded: false).count), transcript,
    ] {
      #expect(try await phone.isRefused(work, below: below), "\(below)")
    }
    let listed = try #require(try await phone.named.list(phone.file(work))?.entries)
    #expect(listed.filter { $0.kind == .symlink }.allSatisfy { $0.size == 0 && $0.targetKind == nil })
    #expect(!(try phone.host.logText()).contains("SECRET"))
  }

  @Test(.timeLimit(.minutes(3)))
  func aMessageOfAnotherConversationNamesNothingHere() async throws {
    var phone = try await phone()
    defer { phone.stop() }
    let file = try phone.host.makeFile("made/a.md", "SECRET")
    try phone.claude.write(ClaudeRow.user("question"), ClaudeRow.says("`\(file)`"), to: FakeClaude.second)
    let elsewhere = phone.claude.lastEntry(FakeClaude.second)
    #expect(try await phone.isRefused(file, entry: elsewhere))
    let shown = phone.conversation
    var info = stat()
    try #require(stat(phone.claude.conversation(FakeClaude.second).path(percentEncoded: false), &info) == 0)
    let born = Int64(info.st_birthtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_birthtimespec.tv_nsec)
    phone.conversation = "\(FakeClaude.second):\(info.st_ino):\(born):\(UUID().uuidString)"
    let answer = try await phone.named.read(phone.file(file, entry: elsewhere))
    #expect(answer?.error == DeviceNamedFiles.otherConversation)

    try phone.claude.isIn(FakeClaude.second)
    #expect(try await phone.text(file, entry: elsewhere) == "SECRET")
    phone.conversation = shown
    let after = try await phone.named.read(phone.file(file, entry: elsewhere))
    #expect(after?.error == DeviceNamedFiles.otherConversation)
  }

  @Test(.timeLimit(.minutes(3)))
  func afterAClearTheOldMessagesOpenNothing() async throws {
    let phone = try await phone()
    defer { phone.stop() }
    let file = try phone.host.makeFile("made/a.md", "made-up")
    try phone.says(file)
    let entry = phone.claude.lastEntry()
    #expect(try await phone.text(file, entry: entry) == "made-up")
    try phone.claude.write(ClaudeRow.user("after a clear"), to: FakeClaude.second)
    try phone.claude.isIn(FakeClaude.second)
    for _ in 0..<2 {
      let answer = try await phone.named.read(phone.file(file, entry: entry))
      #expect(answer?.error == DeviceNamedFiles.otherConversation && answer?.text == nil)
    }
    let refusals = try phone.host.logEntries().filter { $0.event == .refused }
    #expect(refusals.count == 2 && refusals.allSatisfy { $0.action == "named read" })
  }

  @Test(.timeLimit(.minutes(3)))
  func whatOnlyOthersNameStaysClosed() async throws {
    let phone = try await phone()
    defer { phone.stop() }
    let file = try phone.host.makeFile("made/a.md", "made-up")
    for row in [
      ClaudeRow.user("look at `\(file)`"), ClaudeRow.returns("t", "\(file)"), ClaudeRow.queued(file, origin: "human"),
      ClaudeRow.uses("t", "Read", ["file_path": file]), ClaudeRow.uses("t", "Bash", ["command": "cat \(file)"]),
      ClaudeRow.assistant([["type": "thinking", "thinking": file]]),
      ClaudeRow.assistant([["type": "text", "text": file]], ["isSidechain": true]),
    ] {
      try phone.claude.write(row, to: FakeClaude.first)
      #expect(try await phone.isRefused(file), "\(String(bytes: row, encoding: .utf8) ?? "")")
    }
    try phone.claude.write(ClaudeRow.uses("t", "Write", ["file_path": file]), to: FakeClaude.first)
    #expect(try await phone.text(file) == "made-up")
  }

  @Test(.timeLimit(.minutes(3)))
  func theClosedPlacesStayClosedOverSSH() async throws {
    let phone = try await phone(environment: ["CLAUDE_CODE_TMPDIR": "/private/tmp"])
    defer { phone.stop() }
    let home = phone.host.paths.home.path(percentEncoded: false)
    for name in ["h/Library/a.txt", "h/.zshrc", "h/.config/gh/hosts.yml", "h/notes.md", "made/.env"] {
      _ = try phone.host.makeFile(name, "SECRET")
    }
    let key = try phone.host.makeFile("made/plain.txt", "-----BEGIN OPENSSH PRIVATE KEY-----\nSECRET")
    let root = phone.host.root.path(percentEncoded: false)
    for path in [
      "/tmp", "/private/tmp", "/private/var", "/private/var/folders", "/Users", "/Users/" + NSUserName(), "/Volumes",
      "/System/Volumes/Data", "/Applications", "/private/tmp/claude-\(getuid())",
      "/private/tmp/claude-\(getuid())/none/tasks/a.output", root, home, home + "Library", home + "Library/a.txt",
      home + "library/a.txt", home + ".zshrc", home + ".config/gh/hosts.yml", home + ".kage/device-log.ndjson",
      home + ".ssh/authorized_keys", root + "made/.env", key, "/Users/" + NSUserName() + "/.ssh",
      "/Users/" + NSUserName() + "/Library",
    ] {
      let row = ClaudeRow.says("`\(path)`").dropLast()
      guard let named = ClaudeConversation.names(in: row, at: 0, home: "/none")["0.0"]?.first?.path else {
        #expect(path.split(separator: "/").count == 1, "\(path)")
        continue
      }
      try phone.says(path)
      #expect(try await phone.isRefused(named), "\(path)")
      #expect(try await phone.named.read(phone.file(named))?.error == DeviceNamedFiles.closed, "\(path)")
    }
    let notes = home + "notes.md"
    try phone.says(notes)
    #expect(try await phone.text(notes) == "SECRET")
  }

  @Test(.timeLimit(.minutes(3)))
  func onlyAScratchpadOfClaudesTemporaryFolderOpens() async throws {
    let folder = "/private/tmp/kgt-\(UUID().uuidString.prefix(8))"
    defer { try? FileManager.default.removeItem(atPath: folder) }
    let phone = try await phone(environment: ["CLAUDE_CODE_TMPDIR": folder])
    defer { phone.stop() }
    let session = folder + "/claude-\(getuid())/-tmp-project/\(FakeClaude.first)"
    for name in ["scratchpad/shot.txt", "tasks/a.output"] {
      let url = URL(filePath: session + "/" + name)
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(name.utf8).write(to: url)
    }
    try phone.says(session + "/scratchpad/shot.txt")
    #expect(try await phone.text(session + "/scratchpad/shot.txt") == "scratchpad/shot.txt")
    try phone.says(session + "/scratchpad")
    #expect(try await phone.named.list(phone.file(session + "/scratchpad"))?.names == ["shot.txt"])
    for path in [session, session + "/tasks", session + "/tasks/a.output", folder + "/claude-\(getuid())"] {
      try phone.says(path)
      #expect(try await phone.isRefused(path), "\(path)")
    }
  }
}
