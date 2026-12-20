import Foundation
import Testing

@testable import supacode

extension DeviceNamedFilesTests {
  @Test(.timeLimit(.minutes(2)))
  func whatClaudeNamesOpensWithoutKagesHooksAsItsChatDoes() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let file = try host.makeFile("h/work/report.md", "report")
    let claudes = SessionClaudes(host: host)
    let line = try await claudes.claude()
    try await claudes.run(line.text)
    let claude = try claudes.talks(try await claudes.pid(line.started), ClaudeRow.says("`~/work/report.md`"))
    host.lists(nil)
    let chat = try host.chat(device)
    defer { chat.stop() }
    #expect(await chat.waits(for: "}\n"))
    let page = try #require(chat.frames.first?.page)
    let entry = try #require(page.entries.last)
    let name = try #require(entry.names?.first, "the chat is sent no names")
    #expect(name == ClaudeNamedPath(text: "~/work/report.md", path: file))
    let named = try host.named(device)
    defer { named.stop() }
    let asked = DeviceNamedFile(conversation: page.conversation, entry: entry.id, path: name.path)
    #expect(try await named.read(asked)?.text == "report")
    claude.end()
    #expect(try await host.eventually { ProcessIdentity.of(claude.pid) == nil })
    #expect(try await named.read(asked)?.error?.message == DeviceGateRefusal.unknownTarget.message)
  }

  @Test(.timeLimit(.minutes(2)), arguments: [true, false])
  func theFoldersOfAClaudeInAnotherTabStayClosedAlsoWithoutKagesHooks(_ hasHooks: Bool) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    host.lists(claude.pid)
    let other = try await FakeClaude.start(
      in: host, session: DeviceGateHost.stoppedSession,
      folder: host.root.appending(path: "second-account", directoryHint: .isDirectory),
      environment: ["CLAUDE_CODE_TMPDIR": host.root.appending(path: "temporary").path(percentEncoded: false)])
    host.lists(hasHooks ? other.pid : nil, in: DeviceGateHost.stoppedSession)
    let ordinary = try host.makeFile("made/a.md", "ordinary")
    let closed = try ["second-account/settings.json", "temporary/claude-\(getuid())/-a/s/tasks/a.output"].map {
      try host.makeFile($0, "SECRET")
    }
    let named = try host.named(device)
    defer { named.stop() }
    let chat = try host.chat(device)
    defer { chat.stop() }
    try claude.write(ClaudeRow.user("made-up question"), to: FakeClaude.first)
    #expect(await chat.waits(for: "made-up question"))
    let conversation = try #require(chat.frames.last?.page?.conversation)
    for (path, isOpen) in [(ordinary, true)] + closed.map({ ($0, false) }) {
      try claude.write(ClaudeRow.says("`\(path)`"), to: FakeClaude.first)
      let asked = DeviceNamedFile(conversation: conversation, entry: claude.lastEntry(), path: path)
      let answer = try await named.read(asked)
      #expect(isOpen ? answer?.text == "ordinary" : answer?.error == DeviceNamedFiles.closed, "\(path)")
    }
  }
}
