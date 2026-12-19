import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateChatTests {
  private static let listedTab = DeviceGateSnapshot.Tab(
    id: "1", zmxSession: DeviceGateHost.session, agents: [DeviceGateSnapshot.Agent(kind: "claude", processID: 42)])

  private static func plan(_ session: String, _ tabs: DeviceGateSnapshot.Tab...) -> Result<
    DeviceGatePlan, DeviceGateRefusal
  > {
    let worktree = DeviceGateSnapshot.Worktree(id: "/p", path: "/p", tabs: tabs)
    let snapshot = DeviceGateSnapshot(repositories: [.init(rootPath: "/p", worktrees: [worktree])])
    return DeviceGatePolicy.plan(for: .chat(session: session), access: .view, snapshot: snapshot)
  }

  @Test(arguments: [
    String(DeviceGateHost.session.dropLast()), "supa-", "", DeviceGateHost.session + "0", DeviceGateHost.session + "/",
    DeviceGateHost.session.uppercased(), DeviceGateHost.unlistedSession,
  ])
  func onlyAListedTabWithClaudeHasAChat(_ name: String) {
    let session = DeviceGateHost.session
    #expect(Self.plan(session, Self.listedTab) == .success(.chat(session: session, processID: 42)))
    #expect(Self.plan(name, Self.listedTab) == .failure(.unknownTarget))
    for agents in [
      nil, [], [DeviceGateSnapshot.Agent(kind: "codex", processID: 42)],
      [DeviceGateSnapshot.Agent(kind: "claude", processID: nil)],
      [DeviceGateSnapshot.Agent(kind: "claude", processID: 0)],
      [DeviceGateSnapshot.Agent(kind: "claude", processID: -1)],
    ] {
      let tab = DeviceGateSnapshot.Tab(id: "1", zmxSession: session, agents: agents)
      #expect(Self.plan(session, tab) == .failure(.unknownTarget))
    }
    let other = DeviceGateSnapshot.Tab(id: "2", zmxSession: session, agents: nil)
    let claudeElsewhere = DeviceGateSnapshot.Tab(id: "1", zmxSession: name, agents: Self.listedTab.agents)
    #expect(Self.plan(session, claudeElsewhere, other) == .failure(.unknownTarget))
  }

  @Test func aChatNeverConnectsToTheTerminal() {
    #expect(DeviceGatePlan.chat(session: DeviceGateHost.session, processID: 42).session == nil)
  }

  @Test(.timeLimit(.minutes(2)), arguments: DeviceAccess.allCases)
  func aDeviceReadsTheConversationLive(_ access: DeviceAccess) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(
      ClaudeRow.user("made-up question"), ClaudeRow.uses("t1", "Bash", ["command": "ls -l"]),
      ClaudeRow.returns("t1", "made-up output"), to: FakeClaude.first)
    host.lists(claude.pid)
    let chat = try host.chat(device, access)
    defer { chat.stop() }
    #expect(await chat.waits(for: "}\n"))
    let page = try #require(chat.frames.first?.page)
    #expect(page.from == 0)
    #expect(
      page.entries.map(\.kind) == [
        .user(text: "made-up question", images: 0), .step(toolUseID: "t1", name: "Bash", summary: "ls -l"),
        .result(toolUseID: "t1", isError: false, isHidden: false),
      ])

    try chat.ask(
      .details(
        conversation: page.conversation, toolUseID: "t1", stepAt: try #require(page.entries[safe: 1]?.id),
        resultAt: page.entries[safe: 2]?.id))
    #expect(await chat.waits(for: "\"made-up output\""))

    try claude.write(ClaudeRow.says("made-up answer"), to: FakeClaude.first)
    #expect(await chat.waits(for: "made-up answer"))
    let added = try #require(chat.frames.last?.page)
    #expect(added.conversation == page.conversation && added.from == page.upTo)

    try claude.write(ClaudeRow.user("after a clear"), to: FakeClaude.second)
    try claude.isIn(FakeClaude.second)
    #expect(await chat.waits(for: "after a clear"))
    let opened = try #require(chat.frames.last?.page)
    #expect(chat.frames.last == .opened(opened))
    #expect(opened.conversation != page.conversation && opened.from == 0)

    try chat.closeInput()
    #expect(await chat.exitStatus() == 0)
    #expect(host.queries.value.isEmpty && host.commands.value.isEmpty)
    #expect(try host.logEntries().compactMap(\.action) == ["chat"])
    let log = try host.logText()
    for text in ["made-up", "after a clear", FakeClaude.first, "ls -l", ".claude"] { #expect(!log.contains(text)) }
  }

  @Test(.timeLimit(.minutes(2)))
  func theChatEndsWithClaude() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    host.lists(claude.pid)
    let chat = try host.chat(device)
    defer { chat.stop() }
    #expect(await chat.waits(for: "}\n"))
    #expect(
      chat.frames == [.opened(DeviceChatPage(conversation: FakeClaude.first, from: 0, upTo: 0, entries: []))])
    try claude.write(ClaudeRow.says("the last words"), to: FakeClaude.first)
    claude.process.terminate()
    #expect(await chat.waits(for: "ended"))
    #expect(chat.frames.last == .ended)
    #expect(chat.holds("the last words"))
    #expect(await chat.exitStatus() == 0)
  }

  @Test(.timeLimit(.minutes(2)))
  func readingNeverTypesIntoOrResizesTheSession() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let size = try await host.terminalSize()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.user("hello"), to: FakeClaude.first)
    host.lists(claude.pid)
    for hostile in DeviceGateViewTests.hostileInputs {
      let chat = try host.chat(device, .typing)
      #expect(await chat.waits(for: "hello"))
      try chat.send(hostile + Data("\n".utf8))
      #expect(await chat.exitStatus() == 77)
    }
    let refusals = try host.logEntries().filter { $0.event == .refused }
    #expect(refusals.count == DeviceGateViewTests.hostileInputs.count)
    #expect(refusals.allSatisfy { $0.reason == "malformed" && $0.action == "chat" })
    #expect(try await !host.screen().contains("INTRUDER"))
    #expect(try await host.terminalSize() == size)
    await host.stopSession()
  }

  @Test(.timeLimit(.minutes(2)))
  func aRefusedRequestIsAnsweredWithNothing() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.user("made-up question"), to: FakeClaude.first)
    host.lists(claude.pid)
    let chat = try host.chat(device)
    defer { chat.stop() }
    #expect(await chat.waits { !chat.frames.isEmpty })
    let page = try #require(chat.frames.first?.page)
    try chat.ask(.details(conversation: page.conversation, toolUseID: "t1", stepAt: "0.0", resultAt: nil))
    try chat.ask(.older(conversation: page.conversation, before: 1))
    #expect(await chat.waits { chat.frames.count == 3 })
    try chat.closeInput()
    #expect(await chat.exitStatus() == 0)
    let nothing = DeviceChatDetails(
      conversation: page.conversation, toolUseID: "t1", path: nil, input: "", diff: nil, output: nil, isCut: false)
    let unmoved = DeviceChatPage(conversation: page.conversation, from: 1, upTo: 1, entries: [])
    #expect(Array(chat.frames.dropFirst()) == [.details(nothing), .older(unmoved)])
    #expect(try host.logEntries().filter { $0.event == .refused }.map(\.reason) == ["unknownTarget", "unknownTarget"])
  }

  @Test(.timeLimit(.minutes(2)))
  func aRequestThatNeverEndsIsRefused() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    host.lists(claude.pid)
    let endless = Data(repeating: UInt8(ascii: "x"), count: 2 * DeviceChat.longestRequest)
    let chat = try host.chat(device)
    defer { chat.stop() }
    #expect(await chat.waits(for: "}\n"))
    try? chat.send(endless)
    #expect(await chat.exitStatus() == 77)
  }

  @Test(.timeLimit(.minutes(2)))
  func aChatOpensNoConnectionToZmx() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let path = host.root.appending(path: "z/" + DeviceGateHost.session).path(percentEncoded: false)
    let zmx = try RecordingZmxServer(path: path)
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    host.lists(claude.pid)
    let chat = try host.chat(device)
    #expect(await chat.waits(for: "}\n"))
    try chat.closeInput()
    #expect(await chat.exitStatus() == 0)
    #expect(!zmx.wasReached.value)
  }

  @Test(.timeLimit(.minutes(2)))
  func aTabWithoutItsOwnClaudeIsRefused() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    func refuses(_ session: String = DeviceGateHost.session) async throws {
      let run = try await host.gate("kage1 chat \(session)", as: device, .view)
      #expect(run.status == 77 && run.output.isEmpty, "\(run)")
      #expect(run.error.contains(DeviceGateRefusal.unknownTarget.message))
    }
    try await refuses()
    try await refuses(DeviceGateHost.unlistedSession)

    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.user("hello"), to: FakeClaude.first)
    host.lists(nil)
    try await refuses()
    host.lists(claude.pid, kind: "codex")
    try await refuses()
    host.lists(claude.pid, in: DeviceGateHost.stoppedSession)
    try await refuses(DeviceGateHost.stoppedSession)
    try await refuses(DeviceGateHost.session)
    host.lists(getpid())
    try await refuses()
    #expect(try host.logEntries().filter { $0.event == .refused }.allSatisfy { $0.reason == "unknownTarget" })

    host.lists(claude.pid)
    let allowed = try await host.gate("kage1 chat \(DeviceGateHost.session)", as: device, .view)
    #expect(allowed.status == 0)
  }

  @Test(.timeLimit(.minutes(2)))
  func aRemovedDeviceHasNoChat() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.user("hello"), to: FakeClaude.first)
    host.lists(claude.pid)
    try DeviceRegistry(paths: host.paths).remove(device.id)
    for access in DeviceAccess.allCases {
      let run = try await host.gate("kage1 chat \(DeviceGateHost.session)", as: device, access)
      #expect(run.status == 77 && run.output.isEmpty)
      #expect(run.error.contains(DeviceGateRefusal.unknownDevice.message))
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aConversationThatCannotBeReadSaysSo() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.futureMessage(), to: FakeClaude.first)
    host.lists(claude.pid)
    let chat = try host.chat(device)
    defer { chat.stop() }
    #expect(await chat.waits(for: "unreadable"))
    #expect(chat.frames == [.unreadable])
    try claude.write(ClaudeRow.says("readable after all"), to: FakeClaude.first)
    #expect(await chat.waits(for: "readable after all"))
  }
}

extension Array {
  nonisolated subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
