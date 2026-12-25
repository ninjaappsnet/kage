import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// The made-up Kage the gate's tests talk to.
@MainActor
struct DeviceGateHostTests {
  /// The gate waits 25 seconds for the snapshot, and tests beside this one can hold the main actor for longer.
  @Test(arguments: [
    ["query": "host-snapshot"], ["query": "host-notifications"], ["deeplink": "supacode://worktree/w/tab/new"],
  ])
  func itAnswersWhileTheMainActorIsHeld(_ message: [String: String]) throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let socket = host.root.appending(path: host.socketName).path(percentEncoded: false)
    let reply = try #require(TestKageSocket.replyMeanwhileHeld(message, at: socket), "no reply while it was held")
    let json = try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
    #expect(json["ok"] as? Bool == true)
  }

  @Test(.timeLimit(.minutes(1))) func anAnswerWhoseReplyGotLostIsSentAgainAndHandedOverOnce() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true })
    host.claudeRequests = requests
    let device = try host.addDevice()
    try await host.startSession()
    let (hook, id) = (FakeHookConnection(), UUID())
    let command = ClaudeCommandSamples.command
    #expect(requests.ask(id: id, tab: ClaudeQuestionSamples.tab, command: command, from: hook.connection))
    let answer = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .deny(words: "Use make instead."))
    host.losesNextAnswer.setValue([ClaudeRequestQuery.answer.rawValue])
    let run = try await host.answerClaude(try DeviceClaudeRequestsWire.line(answer), as: device)
    #expect(run.status == 0, "\(run)")
    #expect(run.output.contains(#""sent""#), "\(run)")
    #expect(hook.answers == [answer])
    let asked = try host.queries.value.filter { $0["resource"] == ClaudeRequestQuery.answer.rawValue }.map {
      try DeviceClaudeRequestsWire.answer(Data(($0["answer"] ?? "").utf8))
    }
    #expect(asked == [answer, answer])
  }

  @Test(.timeLimit(.minutes(1))) func aListThatGotLostIsAskedForAgain() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    host.claudeRequests = ClaudeRequests(isOn: { true })
    let device = try host.addDevice()
    try await host.startSession()
    host.losesNextAnswer.setValue([ClaudeRequestQuery.list.rawValue])
    let (list, before) = try await host.openList("kage1 requests \(DeviceGateHost.session)", as: device)
    defer { list.stop() }
    #expect(list.holds(#""requests":[]"#), "\(list.errorText)")
    #expect(before.first == DeviceGateRefusal.kageNotRunning.message + "\n", "\(before)")
  }
}
