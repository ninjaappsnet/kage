import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateChatSSHTests {
  private static let command = "kage1 chat \(DeviceGateHost.session)"

  private func startClaude(_ server: DeviceGateSSHServer) async throws -> FakeClaude {
    let claude = try await FakeClaude.start(in: server.host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.user("made-up question"), to: FakeClaude.first)
    server.host.lists(claude.pid)
    return claude
  }

  private func chat(_ server: DeviceGateSSHServer, _ access: DeviceAccess = .view) throws -> DeviceGateStream {
    try DeviceGateStream(
      DeviceGateSSHServer.ssh, server.arguments(access, ["-T"]) + ["127.0.0.1", Self.command],
      environment: server.host.processEnvironment())
  }

  @Test(.timeLimit(.minutes(3)))
  func thePhoneReadsAChatOverSSH() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let claude = try await startClaude(server)
    let rows = (0..<150).map { ClaudeRow.says("answer \($0)") }.reduce(Data(), +)
    try claude.write(rows, to: FakeClaude.first)
    let chat = try chat(server)
    defer { chat.stop() }
    #expect(await chat.waits(for: "answer 149"))
    var first = try #require(chat.frames.first?.page)
    #expect(first.from > 0)
    var entries = first.entries
    for _ in 0..<5 where first.from > 0 {
      let count = chat.frames.count
      try chat.ask(.older(conversation: first.conversation, before: first.from))
      #expect(await chat.waits { chat.frames.count > count })
      guard case .older(let page) = chat.frames.last else { break }
      first = page
      entries = page.entries + entries
    }
    #expect(first.from == 0)
    #expect(
      entries.map(\.kind)
        == [.user(text: "made-up question", images: 0)] + (0..<150).map { .assistant(text: "answer \($0)") })
    try claude.write(ClaudeRow.says("a new answer"), to: FakeClaude.first)
    #expect(await chat.waits(for: "a new answer"))
    try chat.closeInput()
    #expect(await chat.exitStatus() == 0)
  }

  @Test(.timeLimit(.minutes(3)), arguments: DeviceAccess.allCases)
  func noRequestNamesAFileOrAnotherConversation(_ access: DeviceAccess) async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let claude = try await startClaude(server)
    try claude.write(ClaudeRow.user("SECRET"), to: FakeClaude.second)
    let file = claude.conversation(FakeClaude.second).path(percentEncoded: false)
    for command in [
      "kage1 chat", "kage1 chat \(file)", "kage1 chat \(FakeClaude.second)", "\(Self.command) \(FakeClaude.second)",
      "\(Self.command) \(file)", "\(Self.command); cat \(file)", "\(Self.command)\ncat \(file)",
      "\(Self.command)%2F..%2F\(FakeClaude.second)", "kage1 chat \(DeviceGateHost.unlistedSession)",
      "kage1 chat \(DeviceGateHost.stoppedSession)",
    ] {
      let run = try await server.ssh(access, [], command)
      #expect(run.status == 77, "\(command)")
      #expect(run.output.isEmpty, "\(command)")
      #expect(!run.error.contains("SECRET"), "\(command)")
    }
    let allowed = try await server.ssh(access, [], Self.command)
    #expect(allowed.status == 0, "\(allowed.error)")
    #expect(allowed.output.contains("made-up question") && !allowed.output.contains("SECRET"))
  }

  nonisolated enum Elsewhere: CaseIterable, Sendable {
    case inAnotherTab
    case inATerminalOfItsOwn
    case withoutATerminal
    case onlyCallingItselfClaude
  }

  @Test(.timeLimit(.minutes(3)), arguments: Elsewhere.allCases)
  func aTabWithoutAProcessNumberReachesNoOtherConversation(_ place: Elsewhere) async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let host = server.host
    let claudes = SessionClaudes(host: host)
    let line = try await claudes.claude(
      place == .onlyCallingItselfClaude ? "other" : "claude", calledClaude: place == .onlyCallingItselfClaude)
    let pid: pid_t
    switch place {
    case .inAnotherTab:
      try await host.startSession()
      try await claudes.run(line.text, in: DeviceGateHost.stoppedSession)
      pid = try await claudes.pid(line.started)
    case .inATerminalOfItsOwn:
      let script = host.root.appending(path: "elsewhere")
      try Data(line.text.utf8).write(to: script)
      try await claudes.run("script -q /dev/null /bin/bash " + script.path(percentEncoded: false))
      pid = try await claudes.pid(line.started)
    case .withoutATerminal:
      try await host.startSession()
      pid = try await FakeClaude.start(in: host).pid
    case .onlyCallingItselfClaude:
      try await claudes.run(line.text)
      pid = try await claudes.pid(line.started)
    }
    _ = try claudes.talks(pid, ClaudeRow.user("SECRET"))
    host.lists(nil)
    for access in DeviceAccess.allCases {
      let run = try await server.ssh(access, [], Self.command)
      #expect(run.status == 77 && run.output.isEmpty, "\(place) \(run)")
      #expect(!run.error.contains("SECRET"))
    }
    let refusals = try host.logEntries().filter { $0.event == .refused }
    #expect(refusals.map(\.reason) == ["unknownTarget", "unknownTarget"])
    #expect(refusals.allSatisfy { $0.action == "chat" })
  }

  @Test(.timeLimit(.minutes(3)))
  func thePhoneReadsTheTabsOwnClaudeBesideAnothersWithoutAProcessNumber() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let claudes = SessionClaudes(host: server.host)
    let line = try await claudes.claude()
    try await claudes.run(line.text)
    _ = try claudes.talks(try await claudes.pid(line.started), ClaudeRow.user("made-up question"))
    _ = try claudes.talks(
      try await FakeClaude.start(in: server.host).pid, in: FakeClaude.second, ClaudeRow.user("SECRET"))
    server.host.lists(nil)
    let run = try await server.ssh(.view, [], Self.command)
    #expect(run.status == 0 && run.output.contains("made-up question") && !run.output.contains("SECRET"), "\(run)")
  }

  @Test(.timeLimit(.minutes(3)))
  func aRemovedDevicesChatStopsAndStaysClosed() async throws {
    let server = try await DeviceGateSSHServer.start()
    defer { server.stop() }
    let claude = try await startClaude(server)
    let chat = try chat(server)
    defer { chat.stop() }
    #expect(await chat.waits(for: "made-up question"))
    let start = try await server.remove()
    let ended = try #require(await chat.exit())
    #expect(ended.instant - start < .seconds(2))
    try claude.write(ClaudeRow.says("after the removal"), to: FakeClaude.first)
    for access in DeviceAccess.allCases {
      let again = try await server.ssh(access, [], Self.command)
      #expect(again.status == 255 && again.output.isEmpty)
    }
    #expect(!chat.holds("after the removal"))
  }
}
