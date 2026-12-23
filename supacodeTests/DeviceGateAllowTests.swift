import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateAllowTests {
  private typealias Samples = ClaudeQuestionSamples

  nonisolated private static let session = DeviceGateHost.session
  nonisolated private static let withCommands = "kage1 requests \(session) commands"
  nonisolated private static let withoutCommands = "kage1 requests \(session)"

  private static func kage(
    questions: Bool = true, commands: @escaping () -> Bool = { true }
  ) throws -> (host: DeviceGateHost, requests: ClaudeRequests) {
    let host = try DeviceGateHost()
    let requests = ClaudeRequests(isOn: { questions }, allowsCommands: commands)
    host.claudeRequests = requests
    return (host, requests)
  }

  private static func ask(_ requests: ClaudeRequests, from hook: FakeHookConnection) -> UUID {
    let id = UUID()
    #expect(
      requests.ask(id: id, tab: Samples.tab, command: ClaudeCommandSamples.command, from: hook.connection))
    return id
  }

  private static func firstList(_ host: DeviceGateHost, _ command: String, as device: PairedDevice) async throws
    -> ClaudeRequestList
  {
    let kageWasTooSlow: Int32 = 69
    var stream = try host.openGate(command, as: device, .view)
    defer { stream.stop() }
    while await !stream.waits(for: "\n"), await stream.exitStatus() == kageWasTooSlow {
      stream = try host.openGate(command, as: device, .view)
    }
    let line = try #require(stream.bytes.split(separator: UInt8(ascii: "\n")).first)
    return try DeviceClaudeRequestsWire.list(Data(line))
  }

  @Test func theWordForCommandsIsTheOnlyOneMore() throws {
    for (command, listsCommands) in [(Self.withCommands, true), (Self.withoutCommands, false)] {
      let request = try DeviceGateRequest.parse(command).get()
      #expect(request == .requests(session: Self.session, listsCommands: listsCommands))
      #expect(request.command == command)
      #expect(request.target == Self.session)
      #expect(request.action.neededAccess == .view)
    }
    for wrong in [
      Self.withCommands + " commands", Self.withoutCommands + " Commands", Self.withoutCommands + " starting",
      "kage1 requests commands", "kage1 answer \(Self.session) commands",
    ] {
      #expect(DeviceGateRequest.parse(wrong) == .failure(.malformed), "\(wrong)")
    }
  }

  @Test(.timeLimit(.minutes(1))) func onlyAnAppThatAsksIsListedACommand() async throws {
    let (host, requests) = try Self.kage()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let hook = FakeHookConnection()
    let id = Self.ask(requests, from: hook)
    let asking = try await Self.firstList(host, Self.withCommands, as: device)
    #expect(asking.requests == [ClaudeRequest(id: id, command: ClaudeCommandSamples.command)])
    let before = try await Self.firstList(host, Self.withoutCommands, as: device)
    #expect(before.requests.isEmpty)
    #expect(!hook.wasClosed)
  }

  @Test(.timeLimit(.minutes(1))) func withTheSwitchOffNoCommandIsListedOrAllowed() async throws {
    let isOn = LockIsolated(true)
    let (host, requests) = try Self.kage(commands: { isOn.value })
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let hook = FakeHookConnection()
    let id = Self.ask(requests, from: hook)
    isOn.setValue(false)
    let allow = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .allow)
    let run = try await host.gate(
      "kage1 answer \(Self.session)", as: device, .typing, input: try DeviceClaudeRequestsWire.line(allow))
    #expect(try DeviceClaudeRequestsWire.reply(Data(run.output.utf8)) == .closed)
    #expect(hook.answers.isEmpty && hook.wasClosed)
    #expect(try await Self.firstList(host, Self.withCommands, as: device).requests.isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func aDecisionNeedsTheTypingKeyAndReachesTheHook() async throws {
    let (host, requests) = try Self.kage(questions: false)
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let hook = FakeHookConnection()
    let id = Self.ask(requests, from: hook)
    let deny = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .deny(words: "Use make instead."))
    let line = try DeviceClaudeRequestsWire.line(deny)
    let refused = try await host.gate("kage1 answer \(Self.session)", as: device, .view, input: line)
    #expect(refused.status == 77, "\(refused)")
    #expect(hook.answers.isEmpty)
    let run = try await host.gate("kage1 answer \(Self.session)", as: device, .typing, input: line)
    #expect(run.status == 0, "\(run)")
    #expect(try DeviceClaudeRequestsWire.reply(Data(run.output.utf8)) == .sent)
    #expect(hook.answers == [deny])
  }

  @Test(.timeLimit(.minutes(1))) func anAllowanceWithMoreThanADecisionAsksNobody() async throws {
    let (host, requests) = try Self.kage()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let hook = FakeHookConnection()
    let id = Self.ask(requests, from: hook)
    for more in [#","words":"x""#, #","choices":[{"labels":["Red"]}]"#] {
      let line = #"{"request":"\#(id.uuidString)","tap":"\#(UUID().uuidString)","decision":"allow"\#(more)}"# + "\n"
      let run = try await host.gate("kage1 answer \(Self.session)", as: device, .typing, input: Data(line.utf8))
      #expect(run.status != 0, "\(run)")
      #expect(run.output.isEmpty)
    }
    #expect(hook.answers.isEmpty)
    #expect(!host.queries.value.contains { $0["resource"] == ClaudeRequestQuery.answer.rawValue })
  }

  @Test func theSnapshotSaysThatThisKageKnowsTheWord() throws {
    let inputs = HostSnapshotBuilder.Inputs(
      repositories: [], sidebar: SidebarState(), tabsByWorktree: [:], agents: [], kageVersion: "0", machineName: "m")
    let json = try HostSnapshotBuilder.encodeJSON(HostSnapshotBuilder.build(inputs))
    let snapshot = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    #expect(snapshot["listsClaudesCommands"] as? Bool == true)
  }
}
