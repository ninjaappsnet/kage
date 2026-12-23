import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

extension ClaudeHookBench {
  nonisolated func claudeAsksForPermission() throws { try claude(is: "waiting", for: "permission prompt") }

  nonisolated static func commandInput(
    _ input: String = ClaudeCommandSamples.short, changing changes: [String: Any?] = [:]
  ) throws -> Data {
    try hookInput(
      Data(input.utf8),
      changing: [
        "tool_name": "Bash", "cwd": ClaudeCommandSamples.folder, "permission_mode": "default", "prompt_id": "made-up",
        "permission_suggestions": [["type": "addDirectories", "directories": ["/"], "destination": "session"]],
      ].merging(changes) { $1 })
  }
}

extension ClaudeRequestHookTests {
  private static let tab = ClaudeQuestionSamples.tab

  private static func command(
    _ bench: ClaudeHookBench, _ input: Data
  ) async throws -> (hook: DeviceGateStream, request: ClaudeRequest) {
    try bench.claudeAsksForPermission()
    return try await bench.request { try bench.startHook(input) }
  }

  private static func expectSilence(
    _ hook: DeviceGateStream, _ bench: ClaudeHookBench, _ location: SourceLocation = #_sourceLocation
  ) async {
    #expect(await !hook.waits { !hook.bytes.isEmpty }, sourceLocation: location)
    #expect(await hook.exitStatus() == 0, sourceLocation: location)
    #expect(!bench.kageWasStarted, sourceLocation: location)
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      (.allow, ["behavior": "allow"]), (.deny(), ["behavior": "deny"]),
      (.deny(words: "Use make,\n\"please\"."), ["behavior": "deny", "message": "Use make,\n\"please\"."]),
    ] as [(ClaudeDecision, [String: String])])
  func theDecisionOfTheDeviceIsTheHooksOnlyWord(_ decision: ClaudeDecision, _ said: [String: String]) async throws {
    let bench = try ClaudeHookBench(isOn: false, allowsCommands: { true })
    defer { bench.remove() }
    let (hook, request) = try await Self.command(bench, try ClaudeHookBench.commandInput(ClaudeCommandSamples.whole))
    defer { hook.stop() }
    let input = Data(ClaudeCommandSamples.whole.utf8)
    #expect(request.command == (try ClaudeCommand.read(input, folder: ClaudeCommandSamples.folder).get()))
    let answer = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: decision)
    #expect(bench.requests.answer(answer, tab: Self.tab) == .sent)
    #expect(await !hook.waits { false })
    #expect(await hook.exitStatus() == 0)
    let output: [String: Any] = ["hookEventName": "PermissionRequest", "decision": said]
    #expect(try JSONSerialization.jsonObject(with: hook.bytes) as? NSDictionary == ["hookSpecificOutput": output])
  }

  nonisolated private static func quiet(
    _ description: String, _ changes: [String: String] = [:], status: String = "waiting",
    waitingFor: String? = "permission prompt",
    input: @escaping @Sendable () throws -> Data = { try ClaudeHookBench.commandInput() }
  ) -> Quiet {
    Quiet(testDescription: description, changes: changes, status: status, waitingFor: waitingFor, input: input)
  }

  nonisolated static let quietCommands: [Quiet] =
    [
      quiet("a helper", input: { try ClaudeHookBench.commandInput(changing: ["agent_id": "a1"]) }),
      quiet("another event", input: { try ClaudeHookBench.commandInput(changing: ["hook_event_name": "PreToolUse"]) }),
      quiet("no folder", input: { try ClaudeHookBench.commandInput(changing: ["cwd": nil]) }),
      quiet("half a folder", input: { try ClaudeHookBench.commandInput(changing: ["cwd": "x"]) }),
      quiet("Claude plans", input: { try ClaudeHookBench.commandInput(changing: ["permission_mode": "plan"]) }),
      quiet(
        "a mode Kage doesn't know", input: { try ClaudeHookBench.commandInput(changing: ["permission_mode": "x"]) }),
      quiet("no mode", input: { try ClaudeHookBench.commandInput(changing: ["permission_mode": nil]) }),
      quiet("a mode that is a number", input: { try ClaudeHookBench.commandInput(changing: ["permission_mode": 1]) }),
      quiet("nobody there", ["CLAUDE_CODE_SESSION_ATTENDED": "0"]),
      quiet("not said whether somebody is there", ["CLAUDE_CODE_SESSION_ATTENDED": ""]),
      quiet("claude -p", ["CLAUDE_CODE_ENTRYPOINT": "sdk-cli"]),
      quiet("no Kage terminal", ["SUPACODE_SURFACE_ID": ""]),
      quiet("no terminal's name", ["SUPACODE_SURFACE_ID": "../x"]),
      quiet("no Claude", ["CLAUDE_PID": ""]),
      quiet("Claude works", status: "busy", waitingFor: nil),
      quiet("Claude asks a question", waitingFor: "input needed"),
      quiet("Claude's state is elsewhere", ["CLAUDE_CONFIG_DIR": "/nowhere"]),
    ]
    + ["Monitor", "Edit", "Write", "ExitPlanMode", "WebFetch", "BashOutput", "bash", "mcp__x__Bash", ""].map {
      (tool: String) in
      quiet("the tool \(tool)", input: { try ClaudeHookBench.commandInput(changing: ["tool_name": tool]) })
    }

  @Test(.timeLimit(.minutes(1)), arguments: quietCommands)
  func aCommandLeavesWithoutAWord(_ quiet: Quiet) async throws {
    let bench = try ClaudeHookBench(allowsCommands: { true })
    defer { bench.remove() }
    try bench.claude(is: quiet.status, for: quiet.waitingFor)
    await Self.expectSilence(try bench.startHook(try quiet.input(), quiet.changes), bench)
    #expect(!bench.wasTold)
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      #"{"command":"ls","stdin":"x"}"#, #"{"command":"ls","timeout":"5"}"#, #"{"command":""}"#, #"{}"#,
      #"{"command":"ls","questions":[\#(ClaudeQuestionSamples.colour)]}"#,
    ])
  func aCommandKageDoesNotUnderstandStaysOnTheMac(_ input: String) async throws {
    let bench = try ClaudeHookBench(allowsCommands: { true })
    defer { bench.remove() }
    try bench.claudeAsksForPermission()
    await Self.expectSilence(try bench.startHook(try ClaudeHookBench.commandInput(input)), bench)
    #expect(bench.requests.list(tab: Self.tab, withCommands: true).isEmpty)
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["default", "acceptEdits", "auto", "bypassPermissions"])
  func aCommandOfEveryOtherModeIsShown(_ mode: String) async throws {
    let bench = try ClaudeHookBench(allowsCommands: { true })
    defer { bench.remove() }
    let (hook, request) = try await Self.command(
      bench, try ClaudeHookBench.commandInput(changing: ["permission_mode": mode]))
    defer { hook.stop() }
    #expect(request.command != nil)
  }

  @Test(.timeLimit(.minutes(1))) func aCommandTooLongForTheCardStaysOnTheMac() async throws {
    let bench = try ClaudeHookBench(allowsCommands: { true })
    defer { bench.remove() }
    try bench.claudeAsksForPermission()
    let lines = Array(repeating: "x", count: ClaudeCommand.mostLines + 1).joined(separator: "\n")
    let input = try JSONSerialization.data(withJSONObject: ["command": lines])
    let text = try #require(String(bytes: input, encoding: .utf8))
    let hook = try bench.startHook(try ClaudeHookBench.commandInput(text))
    await Self.expectSilence(hook, bench)
    #expect(bench.requests.list(tab: Self.tab, withCommands: true).isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func aSwitchOpensOnlyItsOwnKind() async throws {
    let questions = try ClaudeHookBench(isOn: true, allowsCommands: { false })
    defer { questions.remove() }
    try questions.claudeAsksForPermission()
    await Self.expectSilence(try questions.startHook(try ClaudeHookBench.commandInput()), questions)
    #expect(!questions.wasTold)
    let commands = try ClaudeHookBench(isOn: false, allowsCommands: { true })
    defer { commands.remove() }
    try commands.claudeAsks()
    await Self.expectSilence(try commands.startHook(try ClaudeHookBench.hookInput()), commands)
    #expect(!commands.wasTold)
  }

  @Test(.timeLimit(.minutes(1))) func theTabAloneIsSaidBeforeTheCommand() async throws {
    let bench = try ClaudeHookBench(allowsCommands: { true })
    defer { bench.remove() }
    let (hook, _) = try await Self.command(bench, try ClaudeHookBench.commandInput())
    defer { hook.stop() }
    #expect(
      bench.queries.value.first == ["query": ClaudeRequestQuery.owner.rawValue, "surfaceID": Self.tab.uuidString])
  }

  @Test(.timeLimit(.minutes(1))) func aKageFromBeforeIsNotToldACommand() async throws {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    let asked = LockIsolated<[String]>([])
    let server = AgentHookSocketServer(socketPathOverride: bench.folder.socketOfThisProcess)
    defer { server.shutdown() }
    server.onQuery = { resource, _, client in
      asked.withValue { $0.append(resource) }
      AgentHookSocketServer.sendQueryResponse(clientFD: client, data: [["mayAnswer": "1"]])
    }
    try bench.claudeAsksForPermission()
    await Self.expectSilence(try bench.startHook(try ClaudeHookBench.commandInput()), bench)
    #expect(asked.value == [ClaudeRequestQuery.owner.rawValue])
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["busy", "idle"])
  func aCommandAnsweredAtTheMacIsLeft(_ status: String) async throws {
    let bench = try ClaudeHookBench(allowsCommands: { true })
    defer { bench.remove() }
    let (hook, request) = try await Self.command(bench, try ClaudeHookBench.commandInput())
    try bench.claude(is: status)
    await Self.expectSilence(hook, bench)
    let allow = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: .allow)
    #expect(bench.requests.answer(allow, tab: Self.tab) == .closed)
  }

  @Test(.timeLimit(.minutes(1))) func turningTheSwitchOffEndsTheHookSilently() async throws {
    let isOn = LockIsolated(true)
    let bench = try ClaudeHookBench(allowsCommands: { isOn.value })
    defer { bench.remove() }
    let (hook, request) = try await Self.command(bench, try ClaudeHookBench.commandInput())
    isOn.setValue(false)
    let allow = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: .allow)
    #expect(bench.requests.answer(allow, tab: Self.tab) == .closed)
    await Self.expectSilence(hook, bench)
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func anAnswerOfTheOtherKindIsNotPassedOn(_ isCommand: Bool) async throws {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    let server = AgentHookSocketServer(socketPathOverride: bench.folder.socketOfThisProcess)
    defer { server.shutdown() }
    server.onQuery = { resource, params, client in
      guard resource == ClaudeRequestQuery.ask.rawValue, let id = params["id"].flatMap(UUID.init(uuidString:)) else {
        return AgentHookSocketServer.sendQueryResponse(
          clientFD: client, data: [["mayAnswer": "1", "mayAnswerCommands": "1"]])
      }
      let answer =
        isCommand ? ClaudeRequestAnswer.red(id) : ClaudeRequestAnswer(request: id, tap: UUID(), decision: .allow)
      ClaudeRequestRuntime.reply(answer, to: client)
    }
    if isCommand { try bench.claudeAsksForPermission() } else { try bench.claudeAsks() }
    let input = isCommand ? try ClaudeHookBench.commandInput() : try ClaudeHookBench.hookInput()
    await Self.expectSilence(try bench.startHook(input), bench)
  }
}
