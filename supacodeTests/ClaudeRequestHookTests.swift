import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct ClaudeRequestHookTests {
  private typealias Samples = ClaudeQuestionSamples

  private static func expectSilence(
    _ hook: DeviceGateStream, _ bench: ClaudeHookBench, _ location: SourceLocation = #_sourceLocation
  ) async {
    #expect(await !hook.waits { !hook.bytes.isEmpty }, sourceLocation: location)
    #expect(await hook.exitStatus() == 0, sourceLocation: location)
    #expect(!bench.kageWasStarted, sourceLocation: location)
  }

  @Test(.timeLimit(.minutes(1))) func theAnswerOfTheDeviceIsTheHooksOnlyWord() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let input = Samples.input(Samples.colour, Samples.fruit)
    let (hook, request) = try await bench.request { try bench.startHook(try ClaudeHookBench.hookInput(input)) }
    defer { hook.stop() }
    #expect(request.questions == ClaudeQuestions(input: input)?.questions)
    try await bench.pause(1.5)
    let answer = ClaudeRequestAnswer(
      request: request.id, tap: UUID(), choices: [ClaudeChoice(own: "Green"), ClaudeChoice(labels: ["Plum"])])
    #expect(bench.requests.answer(answer, tab: Samples.tab) == .sent)
    #expect(await !hook.waits { false })
    #expect(await hook.exitStatus() == 0)
    let said = try #require(try JSONSerialization.jsonObject(with: hook.bytes) as? NSDictionary)
    var updated = try #require(try JSONSerialization.jsonObject(with: input) as? [String: Any])
    updated["answers"] = ["Which colour?": "Green", "Which fruit?": ["Plum"]] as [String: Any]
    let decision: [String: Any] = ["behavior": "allow", "updatedInput": updated]
    let output: [String: Any] = ["hookEventName": "PermissionRequest", "decision": decision]
    #expect(said == ["hookSpecificOutput": output] as NSDictionary)
    #expect(!bench.kageWasStarted)
  }

  nonisolated struct Quiet: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var changes: [String: String] = [:]
    var status = "waiting"
    var waitingFor: String? = "input needed"
    var input: @Sendable () throws -> Data = { try ClaudeHookBench.hookInput() }
  }

  nonisolated static let quiet: [Quiet] = [
    Quiet(testDescription: "a command", input: { try ClaudeHookBench.hookInput(changing: ["tool_name": "Bash"]) }),
    Quiet(
      testDescription: "a command that looks like a question",
      input: {
        let input = #"{"command":"ls","questions":[\#(ClaudeQuestionSamples.colour)]}"#
        return try ClaudeHookBench.hookInput(Data(input.utf8), changing: ["tool_name": "Bash"])
      }),
    Quiet(testDescription: "a plan", input: { try ClaudeHookBench.hookInput(changing: ["tool_name": "ExitPlanMode"]) }),
    Quiet(
      testDescription: "another event",
      input: { try ClaudeHookBench.hookInput(changing: ["hook_event_name": "PreToolUse"]) }),
    Quiet(testDescription: "a helper", input: { try ClaudeHookBench.hookInput(changing: ["agent_id": "a1"]) }),
    Quiet(
      testDescription: "an unknown form", input: { try ClaudeHookBench.hookInput(Data(#"{"questions":[]}"#.utf8)) }),
    Quiet(testDescription: "no input", input: { Data() }),
    Quiet(testDescription: "broken input", input: { Data(#"{"hook_event_name":"#.utf8) }),
    Quiet(
      testDescription: "more than a question can be",
      input: { try ClaudeHookBench.hookInput(changing: ["cwd": String(repeating: "a", count: 2 << 20)]) }),
    Quiet(testDescription: "nobody there", changes: ["CLAUDE_CODE_SESSION_ATTENDED": "0"]),
    Quiet(testDescription: "not said whether somebody is there", changes: ["CLAUDE_CODE_SESSION_ATTENDED": ""]),
    Quiet(testDescription: "claude -p", changes: ["CLAUDE_CODE_ENTRYPOINT": "sdk-cli"]),
    Quiet(testDescription: "no Kage terminal", changes: ["SUPACODE_SURFACE_ID": ""]),
    Quiet(testDescription: "no terminal's name", changes: ["SUPACODE_SURFACE_ID": "../x"]),
    Quiet(testDescription: "no Claude", changes: ["CLAUDE_PID": ""]),
    Quiet(testDescription: "no process", changes: ["CLAUDE_PID": "../1"]),
    Quiet(testDescription: "Claude works", status: "busy", waitingFor: nil),
    Quiet(testDescription: "Claude waits for a permission", waitingFor: "permission prompt"),
    Quiet(testDescription: "Claude's state is elsewhere", changes: ["CLAUDE_CONFIG_DIR": "/nowhere"]),
  ]

  @Test(.timeLimit(.minutes(1)), arguments: quiet)
  func itLeavesWithoutAWord(_ quiet: Quiet) async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claude(is: quiet.status, for: quiet.waitingFor)
    let hook = try bench.startHook(try quiet.input(), quiet.changes)
    await Self.expectSilence(hook, bench)
    #expect(!bench.wasTold)
  }

  @Test(.timeLimit(.minutes(1))) func theBenchStartsNoHookAgainThatLeftAtOnce() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    var starts = 0
    await withKnownIssue {
      _ = try await bench.request {
        starts += 1
        return try bench.startHook(try ClaudeHookBench.hookInput(), ["SUPACODE_SURFACE_ID": ""])
      }
    }
    #expect(starts == 1)
  }

  @Test(.timeLimit(.minutes(1))) func theStateMayComeALittleLater() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let (hook, _) = try await bench.request {
      try bench.claude(is: "busy")
      let hook = try bench.startHook(try ClaudeHookBench.hookInput())
      try await bench.pause(0.2)
      try bench.claudeAsks()
      return hook
    }
    hook.stop()
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func withoutKageItLeavesAndStartsNone(_ isNamed: Bool) async throws {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    try bench.claudeAsks()
    let hook = try bench.startHook(try ClaudeHookBench.hookInput(), isNamed ? [:] : ["SUPACODE_SOCKET_PATH": ""])
    await Self.expectSilence(hook, bench)
  }

  @Test(.timeLimit(.minutes(1))) func aKageThatMayNotAnswerIsNotToldTheQuestion() async throws {
    let off = try ClaudeHookBench(isOn: false)
    defer { off.remove() }
    let stranger = try ClaudeHookBench()
    defer { stranger.remove() }
    stranger.ownsTheTab = false
    for bench in [off, stranger] {
      try bench.claudeAsks()
      await Self.expectSilence(try bench.startHook(try ClaudeHookBench.hookInput()), bench)
      #expect(bench.received.value == [ClaudeRequestQuery.owner.rawValue])
    }
  }

  @Test(.timeLimit(.minutes(1))) func aKageThatDoesNotAnswerIsLeft() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    bench.answersTheOwner = false
    try bench.claudeAsks()
    let hook = try bench.startHook(try ClaudeHookBench.hookInput(), lifetime: 20)
    await Self.expectSilence(hook, bench)
    #expect(!bench.wasTold)
  }

  @Test(.timeLimit(.minutes(1))) func onlyTheKageOfItsTerminalIsTold() async throws {
    let stranger = try ClaudeHookBench()
    defer { stranger.remove() }
    stranger.ownsTheTab = false
    let process = try ShortLivedProcess()
    let owner = try ClaudeHookBench(runsKage: false)
    defer { owner.remove() }
    try owner.startKage(at: stranger.folder.sockets + "/pid-\(process.pid)")
    try stranger.claudeAsks()
    let (hook, request) = try await owner.request(alsoAsking: [stranger]) {
      try stranger.startHook(try ClaudeHookBench.hookInput())
    }
    defer { hook.stop() }
    #expect(stranger.received.value == [ClaudeRequestQuery.owner.rawValue])
    #expect(owner.requests.answer(.red(request.id), tab: Samples.tab) == .sent)
    #expect(await hook.waits(for: "\n"))
    let pathOnly = try stranger.startHook(try ClaudeHookBench.hookInput(), ["KAGE_SOCKET_PATH_ONLY": "1"])
    await Self.expectSilence(pathOnly, stranger)
    #expect(owner.received.value == [ClaudeRequestQuery.owner, .ask].map(\.rawValue))
    await process.end()
  }

  @Test(.timeLimit(.minutes(1))) func itLeavesWhenKageQuits() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let (hook, _) = try await bench.request { try bench.startHook(try ClaudeHookBench.hookInput()) }
    bench.quitKage()
    await Self.expectSilence(hook, bench)
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["busy", "idle"])
  func itLeavesWhenTheMacWasFaster(_ status: String) async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let (hook, request) = try await bench.request { try bench.startHook(try ClaudeHookBench.hookInput()) }
    try bench.claude(is: status)
    await Self.expectSilence(hook, bench)
    #expect(bench.requests.answer(.red(request.id), tab: Samples.tab) == .closed)
    #expect(bench.requests.list(tab: Samples.tab).isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func anotherPromptOnTheScreenDoesNotEndIt() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let (hook, request) = try await bench.request { try bench.startHook(try ClaudeHookBench.hookInput()) }
    defer { hook.stop() }
    try bench.claude(is: "waiting", for: "permission prompt")
    try await bench.pause(1.5)
    try Data("{".utf8).write(to: bench.state)
    try await bench.pause(1.5)
    #expect(bench.requests.answer(.red(request.id), tab: Samples.tab) == .sent)
    #expect(await hook.waits(for: "\n"))
  }

  @Test(.timeLimit(.minutes(1))) func itLeavesWithClaude() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let claude = try ShortLivedProcess()
    try bench.claudeAsks()
    let state = bench.state.deletingLastPathComponent().appending(path: "\(claude.pid).json")
    try Data(contentsOf: bench.state).write(to: state)
    let (hook, _) = try await bench.request {
      try bench.startHook(try ClaudeHookBench.hookInput(), ["CLAUDE_PID": String(claude.pid)])
    }
    await claude.end()
    await Self.expectSilence(hook, bench)
  }

  @Test(.timeLimit(.minutes(1))) func itDoesNotWaitForEver() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let (hook, _) = try await bench.request {
      try bench.startHook(try ClaudeHookBench.hookInput(), arguments: ["--longest", "1"])
    }
    await Self.expectSilence(hook, bench)
  }

  nonisolated static let answerToAnother = """
    {"request":"00000000-0000-0000-0000-000000000001","tap":"00000000-0000-0000-0000-000000000002",\
    "choices":[{"labels":["Red"]}]}
    """

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      [["json": ClaudeRequestHookTests.answerToAnother]],
      [["json": "allow"]], [[:]], [],
    ])
  func onlyAnAnswerToItsOwnRequestCounts(_ reply: [[String: String]]) async throws {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    let server = AgentHookSocketServer(socketPathOverride: bench.folder.socketOfThisProcess)
    defer { server.shutdown() }
    server.onQuery = { resource, _, client in
      let isOwner = resource == ClaudeRequestQuery.owner.rawValue
      AgentHookSocketServer.sendQueryResponse(clientFD: client, data: isOwner ? [["mayAnswer": "1"]] : reply)
    }
    try bench.claudeAsks()
    await Self.expectSilence(try bench.startHook(try ClaudeHookBench.hookInput()), bench)
  }

  @Test(.timeLimit(.minutes(1))) func anAnswerThatDoesNotFitItsQuestionIsNotPassedOn() async throws {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    let server = AgentHookSocketServer(socketPathOverride: bench.folder.socketOfThisProcess)
    defer { server.shutdown() }
    server.onQuery = { resource, params, client in
      guard resource == ClaudeRequestQuery.ask.rawValue, let id = params["id"].flatMap(UUID.init(uuidString:)) else {
        return AgentHookSocketServer.sendQueryResponse(clientFD: client, data: [["mayAnswer": "1"]])
      }
      let answer = ClaudeRequestAnswer(request: id, tap: UUID(), choices: [ClaudeChoice(labels: ["Green"])])
      let json = (try? JSONEncoder().encode(answer)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
      AgentHookSocketServer.sendQueryResponse(clientFD: client, data: [["json": json]])
    }
    try bench.claudeAsks()
    await Self.expectSilence(try bench.startHook(try ClaudeHookBench.hookInput()), bench)
  }

  @Test(.timeLimit(.minutes(1))) func nothingIsWrittenIntoTheHome() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let home = bench.folder.home
    let before = try FileManager.default.subpathsOfDirectory(atPath: home)
    let (hook, request) = try await bench.request { try bench.startHook(try ClaudeHookBench.hookInput()) }
    #expect(bench.requests.answer(.red(request.id), tab: Samples.tab) == .sent)
    #expect(await hook.waits(for: "\n"))
    #expect(await hook.exitStatus() == 0)
    #expect(try FileManager.default.subpathsOfDirectory(atPath: home) == before)
  }

  @Test(.timeLimit(.minutes(1))) func theTabAloneIsSaidBeforeTheQuestion() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    try bench.claudeAsks()
    let (hook, _) = try await bench.request { try bench.startHook(try ClaudeHookBench.hookInput()) }
    defer { hook.stop() }
    let queries = bench.queries.value
    #expect(queries.first == ["query": ClaudeRequestQuery.owner.rawValue, "surfaceID": Samples.tab.uuidString])
    #expect(queries.map { $0["query"] } == [ClaudeRequestQuery.owner, .ask].map(\.rawValue))
  }

  @Test(.timeLimit(.minutes(1))) func twoKagesSayingMineMeanSilence() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let process = try ShortLivedProcess()
    let other = try ClaudeHookBench(runsKage: false)
    defer { other.remove() }
    try other.startKage(at: bench.folder.sockets + "/pid-\(process.pid)")
    try bench.claudeAsks()
    await Self.expectSilence(try bench.startHook(try ClaudeHookBench.hookInput()), bench)
    #expect(!bench.wasTold)
    #expect(!other.wasTold)
    #expect(other.received.value == [ClaudeRequestQuery.owner.rawValue])
    await process.end()
  }

  @Test(.timeLimit(.minutes(1))) func aTabThatMovedOnAfterMineIsNotAnswered() async throws {
    let first = try ClaudeHookBench()
    defer { first.remove() }
    let process = try ShortLivedProcess()
    let next = try ClaudeHookBench(runsKage: false)
    defer { next.remove() }
    next.ownsTheTab = false
    try next.startKage(at: first.folder.sockets + "/pid-\(process.pid)")
    first.afterTheOwner = {
      first.ownsTheTab = false
      next.ownsTheTab = true
    }
    try first.claudeAsks()
    let hook = try first.startHook(
      try ClaudeHookBench.hookInput(), ["SUPACODE_SOCKET_PATH": first.folder.sockets + "/pid-\(process.pid)"])
    await Self.expectSilence(hook, first)
    #expect(first.requests.list(tab: Samples.tab).isEmpty)
    #expect(!next.wasTold)
    await process.end()
  }

  @Test(.timeLimit(.minutes(1))) func aKageOutsideItsSocketFolderIsNeverAsked() async throws {
    let elsewhere = try ClaudeHookBench()
    defer { elsewhere.remove() }
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    try bench.claudeAsks()
    await Self.expectSilence(try bench.startHook(try ClaudeHookBench.hookInput(), ["SUPACODE_SOCKET_PATH": ""]), bench)
    #expect(elsewhere.received.value.isEmpty)
  }
}
