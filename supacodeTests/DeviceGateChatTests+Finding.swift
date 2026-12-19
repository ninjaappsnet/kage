import Darwin
import Foundation
import Testing

@testable import supacode

extension DeviceGateChatTests {
  private struct Setup {
    let host: DeviceGateHost
    let claude: FakeClaude

    var found: ClaudeProcess? { claude.found(home: host.paths.home) }

    func conversation(_ id: String = FakeClaude.first) -> ClaudeConversationFolder.Found {
      ClaudeConversationFolder(projects: claude.folder.appending(path: "projects").path(percentEncoded: false))
        .conversation(id)
    }

    func text(_ id: String = FakeClaude.first) -> Data? {
      guard case .file(let file) = conversation(id) else { return nil }
      return file.read(0..<100)
    }

    func isRefused(_ id: String = FakeClaude.first) -> Bool {
      if case .refused = conversation(id) { return true }
      return false
    }
  }

  private func setup(_ environment: [String: String] = [:], program: String = "claude", folder: String? = nil)
    async throws -> Setup
  {
    let host = try DeviceGateHost()
    let claude = try await FakeClaude.start(
      in: host, program: program, folder: folder.map { host.root.appending(path: $0, directoryHint: .isDirectory) },
      environment: environment)
    return Setup(host: host, claude: claude)
  }

  @Test(.timeLimit(.minutes(1)))
  func onlyClaudeItselfInThatTabIsClaude() async throws {
    let setup = try await setup()
    defer { setup.host.shutdown() }
    let home = setup.host.paths.home
    #expect(setup.found?.folder == home.path(percentEncoded: false) + ".claude")
    #expect(setup.claude.found(in: DeviceGateHost.stoppedSession, home: home) == nil)
    for pid in [0, -1, 1, getpid(), 999_999] as [pid_t] {
      #expect(ClaudeProcess(pid, session: DeviceGateHost.session, home: home) == nil, "\(pid)")
    }
    for (variables, program) in [
      (["SUPACODE_SURFACE_ID": ""], "claude"), ([:], "claudette"), (["CLAUDE_CONFIG_DIR": "relative/folder"], "claude"),
    ] {
      let other = try await FakeClaude.start(in: setup.host, program: program, environment: variables)
      #expect(other.found(home: home) == nil, "\(program) \(variables)")
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func anotherAccountsConversationsAreInItsOwnFolder() async throws {
    let setup = try await setup(folder: "account")
    defer { setup.host.shutdown() }
    #expect(
      setup.found.map { URL(filePath: $0.folder).standardizedFileURL.path }
        == setup.claude.folder.standardizedFileURL.path)
    try setup.claude.isIn(FakeClaude.first)
    #expect(setup.found?.sessionID == FakeClaude.first)
  }

  @Test(.timeLimit(.minutes(1)))
  func theSessionIsTheOneThisProcessWrote() async throws {
    let setup = try await setup()
    defer { setup.host.shutdown() }
    let claude = setup.claude
    let found = try #require(setup.found)
    #expect(found.sessionID == nil)
    try claude.isIn(FakeClaude.first)
    #expect(found.sessionID == FakeClaude.first)
    try claude.isIn(FakeClaude.second)
    #expect(found.sessionID == FakeClaude.second)

    try claude.isIn(FakeClaude.first, startedAt: .now.addingTimeInterval(-3600))
    #expect(found.sessionID == nil, "a file an earlier process left behind")
    for id in ["../../x", "", "x", FakeClaude.first + "/..", FakeClaude.first + ".jsonl"] {
      try claude.isIn(id)
      #expect(found.sessionID == nil, "\(id)")
    }
    let file = claude.folder.appending(path: "sessions/\(claude.pid).json")
    try Data(#"{"pid":1,"sessionId":"\#(FakeClaude.first)"}"#.utf8).write(to: file)
    #expect(found.sessionID == nil, "another process's file")

    let elsewhere = setup.host.root.appending(path: "elsewhere.json")
    try Data(#"{"pid":\#(claude.pid),"sessionId":"\#(FakeClaude.first)"}"#.utf8).write(to: elsewhere)
    try FileManager.default.removeItem(at: file)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
    #expect(found.sessionID == nil, "a link")
  }

  @Test(.timeLimit(.minutes(1)))
  func aConversationIsAPlainFileInAProjectFolder() async throws {
    let setup = try await setup()
    defer { setup.host.shutdown() }
    guard case .none = setup.conversation() else {
      Issue.record("found a conversation before there was one")
      return
    }
    try setup.claude.write(Data("mine".utf8), to: FakeClaude.first)
    #expect(setup.text() == Data("mine".utf8))
    for id in ["", "..", "../" + FakeClaude.first, FakeClaude.first + "\0", "*", String(FakeClaude.first.dropLast())] {
      #expect(setup.isRefused(id), "\(id)")
    }
    let newer = setup.claude.conversation(FakeClaude.first, project: "-tmp-other")
    try Data("newer".utf8).write(to: newer)
    let old = [FileAttributeKey.modificationDate: Date.now.addingTimeInterval(-100)]
    try FileManager.default.setAttributes(
      old, ofItemAtPath: setup.claude.conversation(FakeClaude.first).path(percentEncoded: false))
    #expect(setup.text() == Data("newer".utf8))
  }

  @Test(.timeLimit(.minutes(1)))
  func noLinkInsideTheProjectsFolderIsFollowed() async throws {
    let setup = try await setup()
    defer { setup.host.shutdown() }
    let secret = setup.host.root.appending(path: "secret", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: secret, withIntermediateDirectories: true)
    let file = secret.appending(path: FakeClaude.first + ".jsonl")
    try ClaudeRow.user("SECRET").write(to: file)

    let link = setup.claude.conversation(FakeClaude.first)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    #expect(setup.isRefused(), "a linked conversation")
    try FileManager.default.removeItem(at: link)

    let folder = setup.claude.folder.appending(path: "projects/linked")
    try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: secret)
    #expect(setup.text() == nil, "a linked project folder")
    try FileManager.default.removeItem(at: folder)

    try FileManager.default.createDirectory(at: link, withIntermediateDirectories: true)
    #expect(setup.isRefused(), "a folder")
    try FileManager.default.removeItem(at: link)
    try #require(mkfifo(link.path(percentEncoded: false), 0o600) == 0)
    #expect(setup.isRefused(), "a pipe")
  }

  @Test(.timeLimit(.minutes(1)))
  func anAccountsLinkToTheSharedProjectsFolderWorks() async throws {
    let setup = try await setup(folder: "account")
    defer { setup.host.shutdown() }
    let projects = setup.claude.folder.appending(path: "projects")
    let shared = setup.host.root.appending(path: "shared")
    try FileManager.default.moveItem(at: projects, to: shared)
    try FileManager.default.createSymbolicLink(at: projects, withDestinationURL: shared)
    try setup.claude.write(Data("mine".utf8), to: FakeClaude.first)
    #expect(setup.text() == Data("mine".utf8))
  }

  @Test func theLookupWaitsForTheSessionAndThenKeepsIt() throws {
    let fixture = try ConversationFixture(ClaudeRow.user("a"))
    var sessions: [String?] = [nil, FakeClaude.first, nil, FakeClaude.second]
    var looks = 0
    var lookup = ClaudeConversationLookup(
      sessionID: {
        looks += 1
        return sessions.isEmpty ? nil : sessions.removeFirst()
      },
      find: { id in
        guard id == FakeClaude.first, let file = try? fixture.open() else { return .none }
        return .file(file)
      })
    func place() -> String {
      switch lookup.place {
      case .notKnownYet: "waiting"
      case .unreadable: "unreadable"
      case .session(let id, let file): id + (file == nil ? "" : " file")
      }
    }
    let start = ContinuousClock.now
    lookup.look(at: start)
    #expect(place() == "waiting")
    lookup.look(at: start + .milliseconds(999))
    #expect(looks == 1)
    lookup.look(at: start + .seconds(1))
    #expect(place() == FakeClaude.first + " file")
    guard case .session(_, let file) = lookup.place else { return }
    lookup.look(at: start + .seconds(2))
    #expect(place() == FakeClaude.first + " file")
    guard case .session(_, let same) = lookup.place else { return }
    #expect(file === same)
    lookup.look(at: start + .seconds(3))
    #expect(place() == FakeClaude.second)
  }

  @Test func aClaudeThatNeverNamesItsSessionIsUnreadable() {
    var lookup = ClaudeConversationLookup(sessionID: { nil }, find: { _ in .none })
    let start = ContinuousClock.now
    for second in 0...4 { lookup.look(at: start + .seconds(second)) }
    if case .notKnownYet = lookup.place {} else { Issue.record("gave up too early") }
    lookup.look(at: start + .seconds(5))
    if case .unreadable = lookup.place {} else { Issue.record("still waiting") }
  }
}
