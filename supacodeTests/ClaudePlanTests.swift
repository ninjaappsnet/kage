import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// A plan from the hook to Kage's list and the person's words back, with the real hook and Kage's real server.
@MainActor
@Suite(.serialized)
struct ClaudePlanTests {
  private typealias Plans = ClaudePlanSamples

  nonisolated private static let tab = ClaudeQuestionSamples.tab
  private static let asksForPlans = ["commands": "1", "changes": "1", "reasons": "1", "plans": "1"]
  private static let waiting = #"{"requests":[],"waiting":{"kind":"permission","words":"approve plan"}}"#
  private static let tooLong =
    #"{"requests":[],"waiting":{"kind":"permission","reason":"planTooLong","words":"approve plan"}}"#

  private static func bench(_ isOn: @escaping () -> Bool = { true }) throws -> ClaudeHookBench {
    try ClaudeHookBench(isOn: false, sendsPlansBack: isOn)
  }

  private static func offered(
    _ message: Data, _ bench: ClaudeHookBench
  ) async throws -> (hook: DeviceGateStream, request: ClaudeRequest) {
    try await bench.request {
      try bench.claudeAsksToWrite(Plans.words)
      return try bench.startHook(message)
    }
  }

  /// Again as long as Kage, which shares this process with every other test, was too slow to answer the hook's first
  /// question: a hook that got no answer shows nothing. One that left sooner than it gives Kage up got its answer.
  @discardableResult
  private static func runSilentHook(
    _ message: Data, _ bench: ClaudeHookBench, words: String = Plans.words, since: Any? = Date.now
  ) async throws -> [String] {
    var gotItsAnswer = false
    var errors: [String] = []
    repeat {
      bench.queries.setValue([])
      try bench.claudeAsksToWrite(words, since: since)
      let began = ContinuousClock.now
      let hook = try bench.startHook(message)
      defer { hook.stop() }
      #expect(await !hook.waits { !hook.bytes.isEmpty })
      let exit = try #require(await hook.exit())
      #expect(exit.status == 0)
      errors.append(hook.errorText)
      #expect(!bench.kageWasStarted)
      try #require(await TestKageSocket.hasHeardAll(at: bench.folder.socketOfThisProcess))
      try #require(!bench.queries.value.isEmpty, "the hook asked Kage nothing")
      gotItsAnswer = exit.instant - began < ClaudeHookBench.shortestPatienceOfAHook
    } while !gotItsAnswer && bench.queries.value.allSatisfy { $0["query"] == ClaudeRequestQuery.owner.rawValue }
    return errors
  }

  private static func list(
    _ bench: ClaudeHookBench, _ params: [String: String] = asksForPlans
  ) async throws -> String {
    let headStart = ClaudeWaits.headStartOfTheHook
    bench.now.withValue { $0 += headStart }
    let list = try await ClaudeChangeSwitchTests.listJSON(params, bench.requests, bench.waits)
    let json = try JSONSerialization.jsonObject(with: list)
    let data = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys, .withoutEscapingSlashes])
    return try #require(String(bytes: data, encoding: .utf8))
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      Plans.text, "x", "\n\n  # Plan \r\n\tstep\r\n \n", "cafe\u{301} \u{202E}back\u{200B} \u{1F468}\u{200D}\u{1F469}",
      "<!-- hidden --> [a](https://example.com/\"x\") \\ / \u{0}\u{1B}[2J",
    ])
  func aPlanIsOfferedExactlyAsClaudeHandedItOver(_ text: String) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let (hook, request) = try await Self.offered(try Plans.message(try Plans.input(text)), bench)
    defer { hook.stop() }
    let plan = try #require(request.plan)
    #expect(Array(plan.text.utf8) == Array(text.utf8))
    #expect(request.isDecided && request.questions.isEmpty && request.command == nil && request.change == nil)
    let asked = bench.queries.value.filter { $0["query"] != ClaudeRequestQuery.list.rawValue }
    #expect(asked.first == ["query": "claude-request-owner", "surfaceID": Self.tab.uuidString])
    #expect(
      asked.last == [
        "query": "claude-request", "surfaceID": Self.tab.uuidString, "id": request.id.uuidString,
        "tool": "ExitPlanMode", "plan": text,
      ], "only the text goes to Kage")
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["Leave the second step out.", "No,\n\"not\" \u{202E}that\t/x."])
  func thePersonsWordsAreTheHooksOnlyWord(_ words: String) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let (hook, request) = try await Self.offered(try Plans.message(try Plans.input()), bench)
    defer { hook.stop() }
    let answer = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: .deny(words: words))
    #expect(bench.requests.answer(answer, tab: Self.tab) == .sent)
    #expect(await !hook.waits { false })
    #expect(await hook.exitStatus() == 0)
    let decision = ["behavior": "deny", "message": words]
    let output: [String: Any] = ["hookEventName": "PermissionRequest", "decision": decision]
    #expect(try JSONSerialization.jsonObject(with: hook.bytes) as? NSDictionary == ["hookSpecificOutput": output])
  }

  /// A pipe nobody writes to holds whoever opens it.
  @Test(.timeLimit(.minutes(1)), arguments: [false, true])
  func thePlansFileIsNeverOpened(_ isTooLong: Bool) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let place = bench.folder.home + "/plan.md"
    try #require(mkfifo(place, 0o600) == 0)
    let text = isTooLong ? String(repeating: "x\n", count: 401) : Plans.text
    let message = try Plans.message(try Plans.input(text, place: place))
    guard !isTooLong else {
      try await Self.runSilentHook(message, bench)
      #expect(try await Self.list(bench) == Self.tooLong)
      return
    }
    let (hook, request) = try await Self.offered(message, bench)
    defer { hook.stop() }
    #expect(request.plan == Plans.plan)
    let answer = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: Plans.sentBack)
    #expect(bench.requests.answer(answer, tab: Self.tab) == .sent)
    #expect(await hook.waits(for: "Leave the second step out."))
  }

  /// Some ways to read a file give up on a pipe at once, so here the file is a real one with another plan in it.
  @Test(.timeLimit(.minutes(1)), arguments: [false, true])
  func noWordOfThePlansFileLeavesTheHook(_ isTooLong: Bool) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let place = bench.folder.home + "/plan.md"
    let words = ["kagefileone", "kagefiletwo"]
    try Data("# \(words[0])\n\n1. \(words[1])\n".utf8).write(to: URL(filePath: place))
    let text = isTooLong ? String(repeating: "x\n", count: 401) : Plans.text
    let message = try Plans.message(try Plans.input(text, place: place))
    var said: [String] = []
    if isTooLong {
      said = try await Self.runSilentHook(message, bench)
      let list = try await Self.list(bench)
      #expect(list == Self.tooLong)
      said.append(list)
    } else {
      let (hook, request) = try await Self.offered(message, bench)
      defer { hook.stop() }
      #expect(request.plan == Plans.plan)
      said.append(try await Self.list(bench))
      let answer = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: Plans.sentBack)
      #expect(bench.requests.answer(answer, tab: Self.tab) == .sent)
      #expect(await !hook.waits { false })
      #expect(await hook.exitStatus() == 0)
      let printed = try #require(String(bytes: hook.bytes, encoding: .utf8))
      #expect(printed.contains("Leave the second step out."))
      said += [printed, hook.errorText]
    }
    said += bench.queries.value.flatMap(\.values)
    for word in words + [place] { #expect(said.allSatisfy { !$0.contains(word) }, "\(word) was said") }
  }

  nonisolated struct Quiet: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var input: @Sendable () throws -> Data = { try Plans.input() }
    var fields: @Sendable () -> [String: Any?] = { [:] }
    var changes: [String: String] = [:]
    var status = "waiting"
    var waitingFor: String? = "permission prompt"
  }

  nonisolated static let quietInputs: [Quiet] = [
    Quiet(testDescription: "no plan", input: { try Plans.input(more: ["plan": Any?.none]) }),
    Quiet(testDescription: "an empty plan", input: { try Plans.input("") }),
    Quiet(testDescription: "a blank plan", input: { try Plans.input(" \n\t\r\n") }),
    Quiet(
      testDescription: "a blank plan that is too long",
      input: { try Plans.input(String(repeating: "\n", count: 500)) }),
    Quiet(testDescription: "a plan that is null", input: { try Plans.input(more: ["plan": NSNull()]) }),
    Quiet(testDescription: "a plan that is a number", input: { try Plans.input(more: ["plan": 1]) }),
    Quiet(testDescription: "a plan that is a list", input: { try Plans.input(more: ["plan": ["x"]]) }),
    Quiet(testDescription: "a place that is a number", input: { try Plans.input(more: ["planFilePath": 1]) }),
    Quiet(testDescription: "a place that is null", input: { try Plans.input(more: ["planFilePath": NSNull()]) }),
    Quiet(testDescription: "prompts that are a text", input: { try Plans.input(more: ["allowedPrompts": "x"]) }),
    Quiet(testDescription: "prompts that are null", input: { try Plans.input(more: ["allowedPrompts": NSNull()]) }),
    Quiet(testDescription: "prompts that are numbers", input: { try Plans.input(more: ["allowedPrompts": [1]]) }),
    Quiet(testDescription: "an unknown field", input: { try Plans.input(more: ["note": "x"]) }),
    Quiet(
      testDescription: "an unknown field of a plan that is too long",
      input: {
        try Plans.input(String(repeating: "x\n", count: 401), more: ["note": "x"])
      }),
    Quiet(testDescription: "another name's case", input: { try Plans.input(more: ["Plan": "x"]) }),
  ]

  nonisolated static let quietPlans: [Quiet] =
    quietInputs + [
      Quiet(testDescription: "a helper", fields: { ["agent_id": "a1"] }),
      Quiet(testDescription: "another event", fields: { ["hook_event_name": "PreToolUse"] }),
      Quiet(testDescription: "no mode", fields: { ["permission_mode": Any?.none] }),
      Quiet(testDescription: "a mode that is no text", fields: { ["permission_mode": 1] }),
      Quiet(testDescription: "nobody there", changes: ["CLAUDE_CODE_SESSION_ATTENDED": "0"]),
      Quiet(testDescription: "claude -p", changes: ["CLAUDE_CODE_ENTRYPOINT": "sdk-cli"]),
      Quiet(testDescription: "no Kage terminal", changes: ["SUPACODE_SURFACE_ID": ""]),
      Quiet(testDescription: "Claude works", status: "busy", waitingFor: nil),
      Quiet(testDescription: "Claude asks a question", waitingFor: "input needed"),
    ]
    + ["default", "acceptEdits", "auto", "bypassPermissions", "dontAsk", "manual", "Plan", "plan ", ""].map {
      (mode: String) in
      Quiet(testDescription: "the mode \(mode)", fields: { ["permission_mode": mode] })
    }
    + ["EnterPlanMode", "exitPlanMode", "ExitPlanModeV2", "mcp__x__ExitPlanMode", ""].map { (tool: String) in
      Quiet(testDescription: "the tool \(tool)", fields: { ["tool_name": tool] })
    }

  @Test(.timeLimit(.minutes(1)), arguments: quietPlans)
  func aPlanLeavesWithoutAWord(_ quiet: Quiet) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    bench.reports(Plans.words)
    try bench.claude(is: quiet.status, for: quiet.waitingFor, since: Date.now)
    let message = try Plans.message(try quiet.input(), changing: quiet.fields())
    let hook = try bench.startHook(message, quiet.changes)
    #expect(await !hook.waits { !hook.bytes.isEmpty })
    #expect(await hook.exitStatus() == 0)
    #expect(!bench.wasTold && !bench.kageWasStarted)
    #expect(bench.queries.value.isEmpty, "the hook asked Kage about it")
    #expect(try await Self.list(bench) == Self.waiting)
  }

  /// The same rows without a process, beside the forms that do count.
  @Test func onlyTheKnownFormsAreAPlan() throws {
    #expect(ClaudePlan(input: try Plans.input()) == Plans.plan)
    #expect(ClaudePlan(input: try Plans.input(more: ["planFilePath": Any?.none])) == Plans.plan)
    let prompts = [["tool": "Bash", "prompt": "run the tests"]]
    #expect(ClaudePlan(input: try Plans.input(more: ["allowedPrompts": prompts])) == Plans.plan)
    for quiet in Self.quietInputs { #expect(ClaudePlan(input: try quiet.input()) == nil, "\(quiet.testDescription)") }
    for text in ["", "{", "[]", "3", #"{"plan":"\ud800"}"#] { #expect(ClaudePlan(input: Data(text.utf8)) == nil) }
  }

  @Test(.timeLimit(.minutes(1))) func withTheSwitchOffKageIsNotToldThePlan() async throws {
    let bench = try ClaudeHookBench(isOn: true, allowsCommands: { true }, allowsChanges: { true })
    defer { bench.remove() }
    try await Self.runSilentHook(try Plans.message(try Plans.input()), bench)
    #expect(!bench.wasTold)
    #expect(bench.queries.value.allSatisfy { $0["query"] == "claude-request-owner" })
    #expect(try await Self.list(bench) == Self.waiting)
  }

  nonisolated enum Size: String, CaseIterable, Sendable {
    case lines
    case linesWithoutALastEnd
    case linesOfWhichMostAreBlank
    case bytes
    case bytesOutsideASCII
    case message

    /// A plan of exactly the size that fits, or of one more.
    func text(over: Int) throws -> String {
      switch self {
      case .lines: String(repeating: "x\n", count: 400 + over)
      case .linesWithoutALastEnd: String(repeating: "x\n", count: 399 + over) + "x"
      case .linesOfWhichMostAreBlank: "x" + String(repeating: "\n", count: 399 + over) + "x"
      case .bytes: String(repeating: "x", count: 32_768 + over)
      case .bytesOutsideASCII: String(repeating: "\u{8A08}", count: 10_922) + String(repeating: "x", count: 2 + over)
      case .message: try Plans.text(asking: 65_536 + over)
      }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: Size.allCases)
  func oneMoreThanFitsIsToldAsTooLongAndItsTextIsNotSent(_ size: Size) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let fits = try size.text(over: 0)
    let (hook, request) = try await Self.offered(try Plans.message(try Plans.input(fits)), bench)
    #expect(request.plan == ClaudePlan(text: fits))
    hook.stop()
    _ = await hook.exit()
    let more = try size.text(over: 1)
    #expect(size != .message || more.utf8.count <= 32_768)
    try await Self.runSilentHook(try Plans.message(try Plans.input(more)), bench)
    #expect(try await Self.list(bench) == Self.tooLong)
    #expect(bench.queries.value.allSatisfy { $0["query"] != "claude-request" }, "the text was sent")
    let note = try #require(bench.queries.value.last)
    #expect(Set(note.keys) == ["query", "surfaceID", "tool", "wait"])
    #expect(note["query"] == "claude-change-too-long" && note["tool"] == "ExitPlanMode")
  }

  /// Kage doesn't rely on the hook for what it lists.
  @Test func kageListsNoPlanItCouldNotShow() throws {
    let requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { true })
    let hook = FakeHookConnection()
    let sizes: [Size] = [.lines, .linesOfWhichMostAreBlank, .bytes, .bytesOutsideASCII]
    for text in try ["", " \n"] + sizes.map({ try $0.text(over: 1) }) {
      #expect(
        !requests.ask(id: UUID(), tab: Self.tab, plan: ClaudePlan(text: text), from: hook.connection),
        "\(text.prefix(5))")
    }
    #expect(requests.list(tab: Self.tab, withPlans: true).isEmpty)
    for size in sizes { _ = try requests.ask(plan: ClaudePlan(text: try size.text(over: 0)), from: hook) }
  }

  /// The hook of a prompt that is over can still run when the next one is open.
  @Test(.timeLimit(.minutes(2)), arguments: ["later", "missing", "a word"])
  func aHookThatCantTellThatThePromptIsItsOwnSaysNothingNew(_ since: String) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let time: Any? = since == "later" ? Date.now.addingTimeInterval(600) : since == "missing" ? nil : since
    try await Self.runSilentHook(try Plans.message(try Plans.input(try Size.lines.text(over: 1))), bench, since: time)
    #expect(try await Self.list(bench) == Self.waiting)
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: ["the same report", "another report", "words that only begin so", "the switch", "the tab"])
  func whatHappensBeforeTheNoteKeepsItAway(_ what: String) async throws {
    var isOn = true
    let bench = try Self.bench({ isOn })
    defer { bench.remove() }
    let words =
      what == "another report" ? "approve Write: a.txt" : what.hasPrefix("words") ? "approve plans" : Plans.words
    bench.afterTheOwner = {
      switch what {
      case "the switch": isOn = false
      case "the tab": bench.ownsTheTab = false
      default: bench.reports(words)
      }
    }
    let first = what.hasPrefix("words") ? words : Plans.words
    if what.hasPrefix("words") { bench.afterTheOwner = nil }
    try await Self.runSilentHook(
      try Plans.message(try Plans.input(try Size.lines.text(over: 1))), bench, words: first)
    #expect(bench.queries.value.contains { $0["query"] == "claude-change-too-long" })
    (isOn, bench.ownsTheTab) = (true, true)
    #expect(try await Self.list(bench) == Self.waiting.replacing("approve plan", with: words))
  }

  @Test(.timeLimit(.minutes(1))) func theWordFollowsItsSwitchItsTabAndWhatTheAppAskedFor() async throws {
    var isOn = true
    let bench = try ClaudeHookBench(
      isOn: true, allowsCommands: { true }, allowsChanges: { true }, sendsPlansBack: { isOn })
    defer { bench.remove() }
    try await Self.runSilentHook(try Plans.message(try Plans.input(try Size.lines.text(over: 1))), bench)
    #expect(try await Self.list(bench) == Self.tooLong)
    for missing in ["reasons", "plans"] {
      let params = Self.asksForPlans.filter { $0.key != missing }
      #expect(try await Self.list(bench, params) == Self.waiting, "without \(missing)")
    }
    let elsewhere = try await ClaudeChangeSwitchTests.listJSON(
      Self.asksForPlans, bench.requests, bench.waits, ownsTab: false)
    #expect(
      try DeviceClaudeRequestsWire.list(elsewhere).waiting == ClaudeWaiting(kind: .permission, words: "approve plan"))
    isOn = false
    #expect(try await Self.list(bench) == Self.waiting)
  }

  nonisolated static let noAnswers: [ClaudeRequestAnswer.Content] = [
    .decision(.allow), .decision(.deny()), .decision(.deny(words: "")), .decision(.deny(words: " \n\t")),
    .decision(.deny(words: String(repeating: "x", count: 4_001))), .decision(.deny(words: "a\u{1B}[2J")),
    .choices([]), .choices([ClaudeChoice(labels: ["Red"])]), .choices([ClaudeChoice(own: "x")]),
  ]

  private static func answer(_ content: ClaudeRequestAnswer.Content, to id: UUID) -> ClaudeRequestAnswer {
    switch content {
    case .choices(let choices): ClaudeRequestAnswer(request: id, tap: UUID(), choices: choices)
    case .decision(let decision): ClaudeRequestAnswer(request: id, tap: UUID(), decision: decision)
    }
  }

  @Test(arguments: noAnswers.indices) func kageRefusesEverythingButWordsAndThePlanStaysOpen(_ index: Int) throws {
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, sendsPlansBack: { true })
    let hook = FakeHookConnection()
    let id = try requests.ask(from: hook)
    let answer = Self.answer(Self.noAnswers[index], to: id)
    for _ in 0..<2 { #expect(requests.answer(answer, tab: Self.tab) == .refused) }
    #expect(hook.answers.isEmpty && !hook.wasClosed)
    #expect(requests.list(tab: Self.tab, withPlans: true).map(\.id) == [id])
    let words = String(repeating: "x", count: 4_000)
    let sent = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .deny(words: words))
    #expect(requests.answer(sent, tab: Self.tab) == .sent)
    #expect(hook.answers == [sent])
  }

  /// Whatever a Kage would pass on, the hook prints words or nothing.
  @Test(.timeLimit(.minutes(1)), arguments: noAnswers.indices)
  func theHookPrintsNothingForEverythingButWords(_ index: Int) async throws {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    let content = Self.noAnswers[index]
    let wasAsked = LockIsolated(false)
    let server = AgentHookSocketServer(socketPathOverride: bench.folder.socketOfThisProcess)
    defer { server.shutdown() }
    server.onQuery = { resource, params, client in
      guard resource == ClaudeRequestQuery.ask.rawValue, let id = params["id"].flatMap(UUID.init(uuidString:)) else {
        return AgentHookSocketServer.sendQueryResponse(clientFD: client, data: [["mayAnswerPlans": "1"]])
      }
      wasAsked.setValue(true)
      ClaudeRequestRuntime.reply(Self.answer(content, to: id), to: client)
    }
    while !wasAsked.value {
      try bench.claude(is: "waiting", for: "permission prompt", since: Date.now)
      let hook = try bench.startHook(try Plans.message(try Plans.input()))
      defer { hook.stop() }
      #expect(await !hook.waits { !hook.bytes.isEmpty })
      #expect(await hook.exitStatus() == 0)
    }
  }

  @Test func theOnlyAnswerToAPlanIsWords() {
    for content in Self.noAnswers { #expect(ClaudePlan.words(in: content) == nil, "\(content)") }
    let longest = String(repeating: "x", count: 4_000)
    #expect(ClaudePlan.words(in: .decision(.deny(words: longest))) == longest)
  }

  @Test func theSameTapIsHandedOverOnce() throws {
    let requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { true })
    let (hook, next) = (FakeHookConnection(), FakeHookConnection())
    let id = try requests.ask(from: hook)
    let answer = ClaudeRequestAnswer(request: id, tap: UUID(), decision: Plans.sentBack)
    #expect(requests.answer(answer, tab: ClaudeQuestionSamples.otherTab) == .closed)
    #expect(requests.answer(answer, tab: Self.tab) == .sent)
    let second = try requests.ask(from: next)
    #expect(requests.answer(answer, tab: Self.tab) == .sent)
    let other = ClaudeRequestAnswer(request: id, tap: UUID(), decision: Plans.sentBack)
    #expect(requests.answer(other, tab: Self.tab) == .other)
    #expect(hook.answers == [answer] && next.answers.isEmpty)
    #expect(requests.list(tab: Self.tab, withPlans: true).map(\.id) == [second])
  }

  @Test func aPlanReadsBackAsItWasWrittenAndNothingElseDoes() throws {
    let list = ClaudeRequestList(
      requests: [ClaudeRequest(id: UUID(), plan: ClaudePlan(text: "cafe\u{301}\r\n\u{202E}\t"))])
    #expect(try DeviceClaudeRequestsWire.list(DeviceClaudeRequestsWire.line(list)) == list)
    func request(_ fields: String) -> Data { Data(#"{"id":"\#(UUID().uuidString)",\#(fields)}"#.utf8) }
    #expect(throws: Never.self) {
      try JSONDecoder().decode(ClaudeRequest.self, from: request(#""plan":{"text":"x"}"#))
    }
    for fields in [
      #""plan":{}"#, #""plan":"x""#, #""plan":{"text":"x"},"questions":[]"#,
      #""plan":{"text":"x"},"command":{"text":"ls","folder":"/"}"#,
    ] {
      #expect(throws: DecodingError.self) { try JSONDecoder().decode(ClaudeRequest.self, from: request(fields)) }
    }
  }
}
