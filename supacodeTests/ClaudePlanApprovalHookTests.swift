import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// The real hook with Kage's real server, on made-up plans. The hook writes into a pipe of the test, so no Claude takes
/// what it says.
@MainActor
@Suite(.serialized)
struct ClaudePlanApprovalHookTests {
  private typealias Plans = ClaudePlanSamples

  private nonisolated static let tab = ClaudeQuestionSamples.tab
  private nonisolated static let version = ClaudePlanFileSample.version

  /// What the hook of the owner's trial wrote, with a made-up place: one line a mode, in the order of the choices.
  private nonisolated static func trialsLines() throws -> [String] {
    let fixture = KageSources.root.appending(path: "supacodeTests/Fixtures/claude-plan-approvals.jsonl")
    return try String(contentsOf: fixture, encoding: .utf8).split(separator: "\n").map(String.init)
  }

  private static func bench(_ mode: ClaudeModeAfterPlan? = .auto) throws -> ClaudeHookBench {
    let bench = try ClaudeHookBench(isOn: false, sendsPlansBack: { true }, modeAfterApproval: { mode })
    bench.plans = { ClaudePlanApprovalAccess(version: $2, isAsShown: { true }) }
    return bench
  }

  private static func offered(
    _ input: Data, _ bench: ClaudeHookBench, version: Any? = version
  ) async throws -> (hook: DeviceGateStream, request: ClaudeRequest) {
    try await offered(message: try Plans.message(input), bench, version: version)
  }

  private static func offered(
    message: Data, _ bench: ClaudeHookBench, version: Any? = version
  ) async throws -> (hook: DeviceGateStream, request: ClaudeRequest) {
    try await bench.request {
      try bench.claude(is: "waiting", for: "permission prompt", since: Date.now, version: version)
      return try bench.startHook(message)
    }
  }

  private static func asked(_ bench: ClaudeHookBench) throws -> [String: String] {
    try #require(bench.queries.value.last { $0["query"] == ClaudeRequestQuery.ask.rawValue })
  }

  private static func printed(by hook: DeviceGateStream) async throws -> String {
    #expect(await !hook.waits { false })
    #expect(await hook.exitStatus() == 0)
    return try #require(String(bytes: hook.bytes, encoding: .utf8))
  }

  private static func approval(_ bench: ClaudeHookBench) -> [ClaudePlanApproval?] {
    bench.requests.list(tab: tab, withPlans: true, withApprovals: true).map { $0.plan?.approval }
  }

  private nonisolated static let trialsText = "# Say hello\n\n1. Write **hello** into a page\n2. Read it again\n"

  @Test(.timeLimit(.minutes(1))) func anApprovalThroughKageIsWrittenAsTheHookOfTheTrialWroteIt() async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let (hook, request) = try await Self.offered(try Plans.input(Self.trialsText), bench)
    defer { hook.stop() }
    #expect(bench.requests.answer(.approve(request.id), tab: Self.tab) == .sent)
    #expect(try await Self.printed(by: hook) == Self.trialsLines()[2] + "\n")
  }

  /// A Kage that answers at once with what a test gives it, to a hook that named the plan's file or didn't.
  private static func hookSays(
    to answer: @escaping @Sendable (_ request: String) -> String, input: Data, mayApprove: Bool = true
  ) async throws -> String {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    let wasAsked = LockIsolated(false)
    let server = AgentHookSocketServer(socketPathOverride: bench.folder.socketOfThisProcess)
    defer { server.shutdown() }
    server.onQuery = { resource, params, client in
      guard resource == ClaudeRequestQuery.ask.rawValue, let id = params["id"] else {
        let says = ["mayAnswerPlans": "1"].merging(mayApprove ? ["mayApprovePlans": "1"] : [:]) { $1 }
        return AgentHookSocketServer.sendQueryResponse(clientFD: client, data: [says])
      }
      wasAsked.setValue(true)
      AgentHookSocketServer.sendQueryResponse(clientFD: client, data: [["json": answer(id)]])
    }
    while true {
      try bench.claude(is: "waiting", for: "permission prompt", since: Date.now, version: version)
      let hook = try bench.startHook(try Plans.message(input))
      defer { hook.stop() }
      let said = try await printed(by: hook)
      if wasAsked.value { return said }
    }
  }

  private nonisolated static func answer(_ id: String, _ fields: String) -> String {
    #"{"request":"\#(id)","tap":"\#(UUID().uuidString)",\#(fields)}"#
  }

  @Test(.timeLimit(.minutes(1)), arguments: ClaudeModeAfterPlan.allCases)
  func whateverKageSaysTheHookWritesTheModeInTheAnswer(_ mode: ClaudeModeAfterPlan) async throws {
    let said = try await Self.hookSays(
      to: { Self.answer($0, #""decision":"allow","mode":"\#(mode.rawValue)""#) },
      input: try Plans.input(Self.trialsText))
    let index = try #require(ClaudeModeAfterPlan.allCases.firstIndex(of: mode))
    #expect(try said == Self.trialsLines()[index] + "\n")
  }

  @Test(.timeLimit(.minutes(1))) func textOutsideASCIIAndSlashesAreWrittenAsTheyAre() async throws {
    let said = try await Self.hookSays(
      to: { Self.answer($0, #""decision":"allow","mode":"auto""#) },
      input: try Plans.input(
        "\u{E4} \"x\" a/b \u{1F468}\u{200D}\u{1F469}\n", more: ["allowedPrompts": [[String: String]]()]))
    let line = #"""
      {"hookSpecificOutput":{"decision":{"behavior":"allow","updatedInput":{"allowedPrompts":[],"plan":"\#
      \#u{E4} \"x\" a/b \#u{1F468}\#u{200D}\#u{1F469}\n",\#
      "planFilePath":"/Users/someone/.claude/plans/made-up.md"},\#
      "updatedPermissions":[{"destination":"session","mode":"auto","type":"setMode"}]},\#
      "hookEventName":"PermissionRequest"}}
      """#
    #expect(said == line + "\n")
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: [
      #""decision":"allow","mode":"bypassPermissions""#, #""decision":"allow","mode":"dontAsk""#,
      #""decision":"allow","mode":"plan""#, #""decision":"allow","mode":"""#, #""decision":"allow","mode":null"#,
      #""decision":"allow""#, #""decision":"deny","words":"x","mode":"auto""#, #""choices":[],"mode":"auto""#,
    ])
  func theHookWritesNothingForAnyOtherMode(_ fields: String) async throws {
    #expect(try await Self.hookSays(to: { Self.answer($0, fields) }, input: try Plans.input()).isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func theHookApprovesNothingItDidNotNameTheFileOf() async throws {
    let approve: @Sendable (String) -> String = { Self.answer($0, #""decision":"allow","mode":"auto""#) }
    #expect(try await Self.hookSays(to: approve, input: try Plans.input(), mayApprove: false).isEmpty)
    let prompts = try Plans.input(more: ["allowedPrompts": [["tool": "Bash", "prompt": "run the tests"]]])
    #expect(try await Self.hookSays(to: approve, input: prompts).isEmpty)
    let elsewhere: @Sendable (String) -> String = { _ in approve(UUID().uuidString) }
    #expect(try await Self.hookSays(to: elsewhere, input: try Plans.input()).isEmpty, "another request's approval")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [ClaudeModeAfterPlan.auto, nil])
  func kageIsToldTheFileAndTheVersionOnlyWhileItMayApprove(_ mode: ClaudeModeAfterPlan?) async throws {
    let bench = try Self.bench(mode)
    defer { bench.remove() }
    let (hook, request) = try await Self.offered(try Plans.input(), bench)
    defer { hook.stop() }
    var expected = [
      "query": "claude-request", "surfaceID": Self.tab.uuidString, "id": request.id.uuidString,
      "tool": "ExitPlanMode", "plan": Plans.text,
    ]
    if mode != nil { (expected["file"], expected["version"]) = (Plans.place, Self.version) }
    #expect(try Self.asked(bench) == expected)
    #expect(Self.approval(bench) == [mode.map { .offered($0) }])
  }

  @Test(.timeLimit(.minutes(1))) func aModeIsNoAnswerToACommand() async throws {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    let answers = LockIsolated(0)
    let server = AgentHookSocketServer(socketPathOverride: bench.folder.socketOfThisProcess)
    defer { server.shutdown() }
    server.onQuery = { resource, params, client in
      guard resource == ClaudeRequestQuery.ask.rawValue, let id = params["id"] else {
        let says = ["mayAnswerCommands": "1", "mayApprovePlans": "1"]
        return AgentHookSocketServer.sendQueryResponse(clientFD: client, data: [says])
      }
      answers.withValue { $0 += 1 }
      let answer = Self.answer(id, #""decision":"allow","mode":"auto""#)
      AgentHookSocketServer.sendQueryResponse(clientFD: client, data: [["json": answer]])
    }
    let message = try ClaudeHookBench.hookInput(
      Data(#"{"command":"ls"}"#.utf8),
      changing: ["tool_name": "Bash", "permission_mode": "default", "cwd": "/tmp"])
    while answers.value == 0 {
      try bench.claude(is: "waiting", for: "permission prompt", since: Date.now)
      let hook = try bench.startHook(message)
      defer { hook.stop() }
      #expect(try await Self.printed(by: hook).isEmpty)
    }
  }

  nonisolated struct Unnamed: Sendable, CustomTestStringConvertible {
    var testDescription: String
    var input: @Sendable () throws -> Data
    var rewrites: @Sendable (Data) -> Data = { $0 }
  }

  /// Each would hand something back that the card doesn't show, or something else than Claude handed over.
  nonisolated static let unnamed: [Unnamed] = [
    Unnamed(testDescription: "no place", input: { try Plans.input(more: ["planFilePath": Any?.none]) }),
    Unnamed(testDescription: "a place below nothing", input: { try Plans.input(place: ".claude/plans/x.md") }),
    Unnamed(testDescription: "an empty place", input: { try Plans.input(place: "") }),
    Unnamed(
      testDescription: "prompts to be allowed",
      input: { try Plans.input(more: ["allowedPrompts": [["tool": "Bash", "prompt": "run the tests"]]]) }),
    Unnamed(
      testDescription: "a text that is another once it is written again", input: { try Plans.input("MARK# Plan\n") },
      rewrites: { Data(String(bytes: $0, encoding: .utf8)!.replacing("MARK", with: #"\ufeff"#).utf8) }),
  ]

  @Test(.timeLimit(.minutes(1)), arguments: unnamed)
  func aPlanThatCantBeHandedBackAsItCameIsApprovedOnTheMac(_ unnamed: Unnamed) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let (hook, request) = try await Self.offered(
      message: unnamed.rewrites(try Plans.message(try unnamed.input())), bench)
    defer { hook.stop() }
    #expect(try Self.asked(bench).keys.contains("file") == false)
    #expect(Self.approval(bench) == [.onlyOnTheMac])
    #expect(bench.requests.answer(.approve(request.id), tab: Self.tab) == .refused)
    #expect(bench.requests.answer(.sendBack(request.id), tab: Self.tab) == .sent)
    #expect(await hook.waits(for: "Leave the second step out."))
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["a beta", "two parts", "a number", "missing"])
  func aVersionThatIsNoneIsNotTold(_ what: String) async throws {
    let bench = try Self.bench(.alwaysAsks)
    defer { bench.remove() }
    let versions: [String: Any] = ["a beta": "2.1.358-beta", "two parts": "2.1", "a number": 3]
    let stored = versions[what]
    let (hook, _) = try await Self.offered(try Plans.input(), bench, version: stored)
    defer { hook.stop() }
    let asked = try Self.asked(bench)
    #expect(asked["file"] == Plans.place && asked["version"] == nil)
    #expect(Self.approval(bench) == [.untried(version: nil)])
  }

  /// The place needs room in the one question the hook asks, and the text goes first.
  @Test(.timeLimit(.minutes(2)), arguments: [0, 1]) func thePlaceIsLeftOutWhereItDoesNotFit(_ over: Int) async throws {
    let bench = try Self.bench()
    defer { bench.remove() }
    let more = ["file": Plans.place, "version": Self.version]
    let text = try Plans.text(asking: 65_536 + over, with: more)
    let (hook, request) = try await Self.offered(try Plans.input(text), bench)
    defer { hook.stop() }
    #expect(request.plan?.text == text)
    let asked = try Self.asked(bench)
    #expect(asked["file"] == (over == 0 ? Plans.place : nil) && asked["version"] == (over == 0 ? Self.version : nil))
    #expect(Self.approval(bench) == [over == 0 ? .offered(.auto) : .onlyOnTheMac])
  }

  @Test(.timeLimit(.minutes(1))) func aFileThatChangedEndsTheHookWithoutAWord() async throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let bench = try Self.bench()
    defer { bench.remove() }
    bench.plans = sample.read
    let (hook, request) = try await Self.offered(try Plans.input(place: sample.path), bench)
    defer { hook.stop() }
    #expect(Self.approval(bench) == [.offered(.auto)])
    try sample.put(Plans.text + "\n3. Send it\n")
    #expect(bench.requests.answer(.approve(request.id), tab: Self.tab) == .changed)
    #expect(try await Self.printed(by: hook).isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func aFileThatIsNotThePlanAtItsArrivalStaysWithoutAButton() async throws {
    let sample = try ClaudePlanFileSample("another plan\n")
    defer { sample.remove() }
    let bench = try Self.bench()
    defer { bench.remove() }
    bench.plans = sample.read
    let (hook, request) = try await Self.offered(try Plans.input(place: sample.path), bench)
    defer { hook.stop() }
    #expect(Self.approval(bench) == [.onlyOnTheMac])
    try sample.put(Plans.text)
    #expect(Self.approval(bench) == [.onlyOnTheMac])
    #expect(bench.requests.answer(.approve(request.id), tab: Self.tab) == .refused)
  }

  @Test func theOwnerSaysThatPlansMayBeApprovedOnlyThen() {
    func says(_ sends: Bool, _ mode: ClaudeModeAfterPlan?) -> [String: String]? {
      let requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { sends }, modeAfterApproval: { mode })
      return ClaudeRequestRuntime.owner(Self.tab, requests, ClaudeWaits(), ownsTab: { _ in true })
    }
    #expect(says(true, .alwaysAsks) == ["mayAnswerPlans": "1", "mayApprovePlans": "1"])
    #expect(says(true, nil) == ["mayAnswerPlans": "1"])
    #expect(says(false, .auto) == nil)
  }

  /// A hook that named a file to a Kage whose switch was turned off meanwhile.
  @Test func aFileIsNotLookedAtOnceTheSwitchIsOff() throws {
    let looked = LockIsolated(0)
    for mode in [ClaudeModeAfterPlan.auto, nil] {
      let requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { true }, modeAfterApproval: { mode })
      var ends: [Int32] = [-1, -1]
      try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
      defer { close(ends[1]) }
      looked.setValue(0)
      ClaudeRequestRuntime.respond(
        .ask,
        params: [
          "surfaceID": Self.tab.uuidString, "id": UUID().uuidString, "tool": "ExitPlanMode", "plan": Plans.text,
          "file": Plans.place, "version": Self.version,
        ], clientFD: ends[0], requests: requests,
        plans: { _, _, _ in
          looked.withValue { $0 += 1 }
          return nil
        }, ownsTab: { _ in true }, project: { _ in nil })
      #expect(requests.list(tab: Self.tab, withPlans: true).count == 1)
      #expect(looked.value == (mode == nil ? 0 : 1))
      requests.closeAll()
    }
  }
}
