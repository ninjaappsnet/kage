import Darwin
import Foundation
import Testing

@testable import supacode

extension DeviceGateChatTests {
  @Test func aTabWhoseClaudeHasNoProcessNumberHasAChat() {
    let session = DeviceGateHost.session
    func plan(_ agents: DeviceGateSnapshot.Agent...) -> Result<DeviceGatePlan, DeviceGateRefusal> {
      let tab = DeviceGateSnapshot.Tab(id: "1", zmxSession: session, agents: agents)
      let worktree = DeviceGateSnapshot.Worktree(id: "/p", path: "/p", tabs: [tab])
      return DeviceGatePolicy.plan(
        for: .chat(session: session), access: .view,
        snapshot: DeviceGateSnapshot(repositories: [.init(rootPath: "/p", worktrees: [worktree])]))
    }
    for number in [nil, 0, -1, 1] as [Int32?] {
      let claude = DeviceGateSnapshot.Agent(kind: "claude", processID: number)
      #expect(plan(claude) == .success(.chat(session: session, processID: nil)), "\(String(describing: number))")
      #expect(
        plan(.init(kind: "codex", processID: 7), claude, .init(kind: "claude", processID: 42))
          == .success(.chat(session: session, processID: 42)))
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func aChatOpensWithoutKagesHooks() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claudes = SessionClaudes(host: host)
    let line = try await claudes.claude()
    try await claudes.run(line.text)
    let pid = try await claudes.pid(line.started)
    let claude = try claudes.talks(pid, ClaudeRow.user("made-up question"))
    for reported in [nil, getpid(), 999_999] as [pid_t?] {
      host.lists(reported)
      let run = try await host.gate("kage1 chat \(DeviceGateHost.session)", as: device, .view)
      #expect(run.status == 0 && run.output.contains("made-up question"), "\(String(describing: reported)) \(run)")
    }
    let chat = try host.chat(device)
    defer { chat.stop() }
    #expect(await chat.waits(for: "made-up question"))
    claude.end()
    #expect(await chat.waits(for: "ended"))
    #expect(await chat.exitStatus() == 0)
    let gone = try await host.gate("kage1 chat \(DeviceGateHost.session)", as: device, .view)
    #expect(gone.status == 77 && gone.output.isEmpty)
    #expect(gone.error.contains(DeviceGateRefusal.unknownTarget.message))
  }

  @Test(.timeLimit(.minutes(2)))
  func everyChatLooksForClaudeAnew() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claudes = SessionClaudes(host: host)
    let lines = [try await claudes.claude(), try await claudes.claude()]
    try await claudes.run(lines[0].text, lines[1].text)
    host.lists(nil)
    let first = try claudes.talks(try await claudes.pid(lines[0].started), ClaudeRow.user("the first question"))
    let before = try await host.gate("kage1 chat \(DeviceGateHost.session)", as: device, .view)
    #expect(before.output.contains("the first question"), "\(before)")
    first.end()
    _ = try claudes.talks(
      try await claudes.pid(lines[1].started), in: FakeClaude.second, ClaudeRow.user("the second question"))
    let after = try await host.gate("kage1 chat \(DeviceGateHost.session)", as: device, .view)
    #expect(after.output.contains("the second question") && !after.output.contains("the first question"), "\(after)")
  }
}
