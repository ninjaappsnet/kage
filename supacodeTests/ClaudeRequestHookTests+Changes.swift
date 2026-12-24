import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

extension ClaudeRequestHookTests {
  private static let tab = ClaudeQuestionSamples.tab

  private static func bench(
    _ sample: ClaudeChangeSample, allowsCommands: Bool = false, allowsChanges: Bool = true
  ) throws -> ClaudeHookBench {
    let bench = try ClaudeHookBench(
      isOn: false, allowsCommands: { allowsCommands }, allowsChanges: { allowsChanges })
    bench.sample = sample
    try bench.claudeAsksForPermission()
    return bench
  }

  private static func expectSilence(
    _ hook: DeviceGateStream, _ bench: ClaudeHookBench, _ location: SourceLocation = #_sourceLocation
  ) async {
    #expect(await !hook.waits { !hook.bytes.isEmpty }, sourceLocation: location)
    #expect(await hook.exitStatus() == 0, sourceLocation: location)
    #expect(!bench.kageWasStarted, sourceLocation: location)
  }

  private static func message(_ sample: ClaudeChangeSample, changing changes: [String: Any?] = [:]) throws -> Data {
    var json = try #require(try JSONSerialization.jsonObject(with: sample.message) as? [String: Any])
    for (name, value) in changes { json[name] = value }
    return try JSONSerialization.data(withJSONObject: json)
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      (.allow, ["behavior": "allow"]), (.deny(), ["behavior": "deny"]),
      (.deny(words: "Not that,\n\"please\"."), ["behavior": "deny", "message": "Not that,\n\"please\"."]),
    ] as [(ClaudeDecision, [String: String])], [false, true])
  func theDecisionOnAChangeIsTheHooksOnlyWord(
    _ decided: (decision: ClaudeDecision, said: [String: String]), _ isNew: Bool
  ) async throws {
    let sample = try ClaudeChangeSample(isNew: isNew)
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    let suggestions = [
      "permission_suggestions": [["type": "setMode", "mode": "acceptEdits", "destination": "session"]]
    ]
    let input = try Self.message(sample, changing: suggestions)
    let (hook, request) = try await bench.request { try bench.startHook(input) }
    defer { hook.stop() }
    #expect(request.change == sample.change)
    let answer = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: decided.decision)
    #expect(bench.requests.answer(answer, tab: Self.tab) == .sent)
    #expect(await !hook.waits { false })
    #expect(await hook.exitStatus() == 0)
    let output: [String: Any] = ["hookEventName": "PermissionRequest", "decision": decided.said]
    #expect(try JSONSerialization.jsonObject(with: hook.bytes) as? NSDictionary == ["hookSpecificOutput": output])
    #expect((try? String(contentsOfFile: sample.path, encoding: .utf8)) == (isNew ? nil : ClaudeChangeSample.text))
  }

  @Test(.timeLimit(.minutes(1))) func aDroppedAllowanceEndsTheHookSilently() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    let (hook, request) = try await bench.request { try bench.startHook(sample.message) }
    defer { hook.stop() }
    try sample.put("else")
    let allow = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: .allow)
    #expect(bench.requests.answer(allow, tab: Self.tab) == .changed)
    await Self.expectSilence(hook, bench)
  }

  @Test(.timeLimit(.minutes(1))) func theTabAloneIsSaidBeforeTheChangeAndThenClaudesMessageUnchanged() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    let message = try #require(String(bytes: sample.message, encoding: .utf8))
    let (hook, request) = try await bench.request { try bench.startHook(sample.message) }
    defer { hook.stop() }
    let asked = bench.queries.value.filter { $0["query"] != ClaudeRequestQuery.list.rawValue }
    #expect(asked.first == ["query": ClaudeRequestQuery.owner.rawValue, "surfaceID": Self.tab.uuidString])
    #expect(
      asked.last == [
        "query": ClaudeRequestQuery.ask.rawValue, "surfaceID": Self.tab.uuidString, "id": request.id.uuidString,
        "tool": "Edit", "message": message,
      ])
  }

  nonisolated struct QuietChange: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var fields: @Sendable () -> [String: Any?] = { [:] }
    var changes: [String: String] = [:]
    var status = "waiting"
    var waitingFor: String? = "permission prompt"
  }

  nonisolated static let quietChanges: [QuietChange] =
    [
      QuietChange(testDescription: "a helper", fields: { ["agent_id": "a1"] }),
      QuietChange(testDescription: "another event", fields: { ["hook_event_name": "PreToolUse"] }),
      QuietChange(testDescription: "no mode", fields: { ["permission_mode": Any?.none] }),
      QuietChange(testDescription: "nobody there", changes: ["CLAUDE_CODE_SESSION_ATTENDED": "0"]),
      QuietChange(testDescription: "claude -p", changes: ["CLAUDE_CODE_ENTRYPOINT": "sdk-cli"]),
      QuietChange(testDescription: "no Kage terminal", changes: ["SUPACODE_SURFACE_ID": ""]),
      QuietChange(testDescription: "Claude works", status: "busy", waitingFor: nil),
      QuietChange(testDescription: "Claude asks a question", waitingFor: "input needed"),
    ]
    + ["plan", "acceptEdits", "auto", "bypassPermissions", "dontAsk", "manual", "Default", ""].map { (mode: String) in
      QuietChange(testDescription: "the mode \(mode)", fields: { ["permission_mode": mode] })
    }
    + ["NotebookEdit", "MultiEdit", "ExitPlanMode", "Read", "edit", "Update", "mcp__x__Edit", ""].map {
      (tool: String) in
      QuietChange(testDescription: "the tool \(tool)", fields: { ["tool_name": tool] })
    }

  @Test(.timeLimit(.minutes(1)), arguments: quietChanges)
  func aChangeLeavesWithoutAWord(_ quiet: QuietChange) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    try bench.claude(is: quiet.status, for: quiet.waitingFor)
    let input = try Self.message(sample, changing: quiet.fields())
    await Self.expectSilence(try bench.startHook(input, quiet.changes), bench)
    #expect(!bench.wasTold)
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["a field Kage doesn't know", "a hidden file"])
  func aChangeKageCantShowStaysOnTheMac(_ what: String) async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    let input: [String: Any] =
      switch what {
      case "a hidden file": ["file_path": sample.folder + "/.env", "content": "x"]
      default: ["file_path": sample.path, "content": "x", "append": true]
      }
    let message = try Self.message(sample, changing: ["tool_name": "Write", "tool_input": input])
    await Self.expectSilence(try bench.startHook(message), bench)
    #expect(bench.requests.list(tab: Self.tab, withCommands: true, withChanges: true).isEmpty)
  }

  /// Kage could show this one, but its socket takes no query of more than 65,536 bytes.
  @Test(.timeLimit(.minutes(1))) func aWriteTooLongForKagesSocketStaysOnTheMac() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample)
    defer { bench.remove() }
    let text = String(repeating: String(repeating: "x", count: 99) + "\n", count: 700)
    try sample.put(text + "old\n")
    let input = ["file_path": sample.path, "content": text + "new\n"]
    let message = try Self.message(sample, changing: ["tool_name": "Write", "tool_input": input])
    #expect(throws: Never.self) { try sample.read(message, sample.made.project).get() }
    await Self.expectSilence(try bench.startHook(message), bench)
    #expect(bench.requests.list(tab: Self.tab, withCommands: true, withChanges: true).isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func theCommandsSwitchOpensNoChange() async throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let bench = try Self.bench(sample, allowsCommands: true, allowsChanges: false)
    defer { bench.remove() }
    await Self.expectSilence(try bench.startHook(sample.message), bench)
    #expect(!bench.wasTold)
    let changes = try Self.bench(sample)
    defer { changes.remove() }
    await Self.expectSilence(try changes.startHook(try ClaudeHookBench.commandInput()), changes)
    #expect(!changes.wasTold)
  }
}
