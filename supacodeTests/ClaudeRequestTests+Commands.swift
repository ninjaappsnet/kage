import Combine
import ComposableArchitecture
import Foundation
import Sharing
import Testing

@testable import supacode

nonisolated enum ClaudeCommandSamples {
  static let folder = "/Users/someone/project"
  static let whole = #"""
    {"command":"make test\n  && echo \u202Edone","description":"List files","timeout":5000,\#
    "run_in_background":true,"dangerouslyDisableSandbox":false}
    """#
  static let short = #"{"command":"ls -l"}"#

  static var command: ClaudeCommand { ClaudeCommand(text: "ls -l", folder: folder) }
}

@MainActor
extension ClaudeRequestTests {
  private typealias Samples = ClaudeQuestionSamples
  private typealias Commands = ClaudeCommandSamples

  private static func read(_ input: String, folder: String = Commands.folder) -> Result<
    ClaudeCommand, ClaudeCommand.Problem
  > {
    ClaudeCommand.read(Data(input.utf8), folder: folder)
  }

  private static func requests(questions: Bool = false, commands: Bool = true) -> ClaudeRequests {
    ClaudeRequests(isOn: { questions }, allowsCommands: { commands })
  }

  @Test func aCommandIsReadWithEverythingAboutIt() {
    let whole = ClaudeCommand(
      text: "make test\n  && echo \u{202E}done", folder: Commands.folder, description: "List files", timeLimit: 5000,
      runsInBackground: true, leavesTheSandbox: false)
    #expect(Self.read(Commands.whole) == .success(whole))
    #expect(Self.read(Commands.short) == .success(Commands.command))
  }

  @Test(
    arguments: [
      (#"{"command":"ls","stdin":"x"}"#, .field("stdin")), (#"{"command":"ls","timeout":"5"}"#, .field("timeout")),
      (#"{"command":"ls","timeout":null}"#, .field("timeout")),
      (#"{"command":"ls","description":7}"#, .field("description")),
      (#"{"command":"ls","run_in_background":1}"#, .field("run_in_background")),
      (#"{"command":"ls","dangerouslyDisableSandbox":"yes"}"#, .field("dangerouslyDisableSandbox")),
      (#"{"command":["ls"]}"#, .field("command")), (#"{"description":"x"}"#, .field("command")),
      (#"{"command":" \n"}"#, .unreadable), ("[]", .unreadable), ("", .unreadable),
    ] as [(String, ClaudeCommand.Problem)])
  func aCommandWithAnythingKageDoesNotKnowIsNone(_ input: String, _ problem: ClaudeCommand.Problem) {
    #expect(Self.read(input) == .failure(problem))
  }

  @Test func aCommandNeedsItsWholeFolder() {
    for folder in ["", "project", "~/project"] {
      #expect(Self.read(Commands.short, folder: folder) == .failure(.unreadable))
    }
  }

  @Test func aCommandTheCardCannotDrawWholeIsNone() throws {
    func input(_ command: String) throws -> Data { try JSONSerialization.data(withJSONObject: ["command": command]) }
    let most = Array(repeating: "x", count: ClaudeCommand.mostLines).joined(separator: "\n")
    #expect((try? ClaudeCommand.read(input(most), folder: "/").get())?.text == most)
    #expect(ClaudeCommand.read(try input(most + "\nx"), folder: "/") == .failure(.tooLong))
    let long = String(repeating: "x", count: ClaudeCommand.longestInput)
    #expect(ClaudeCommand.read(try input(long), folder: "/") == .failure(.tooLong))
  }

  @Test func everythingTheCardDrawsCountsForItsLimits() throws {
    let breaks = String(repeating: "\n", count: ClaudeCommand.mostLines)
    let returns = String(repeating: "\r\n", count: ClaudeCommand.mostLines)
    let half = String(repeating: "\n", count: ClaudeCommand.mostLines / 2)
    let inputs: [[String: Any]] = [
      ["command": "ls" + returns], ["command": "ls", "description": breaks],
      ["command": "ls" + half, "description": half],
    ]
    for input in inputs {
      let json = try JSONSerialization.data(withJSONObject: input)
      #expect(ClaudeCommand.read(json, folder: "/") == .failure(.tooLong))
    }
    let short = try JSONSerialization.data(withJSONObject: ["command": "ls"])
    #expect(ClaudeCommand.read(short, folder: "/" + breaks) == .failure(.tooLong))
    let long = "/" + String(repeating: "x", count: ClaudeCommand.longestInput)
    #expect(ClaudeCommand.read(short, folder: long) == .failure(.tooLong))
  }

  @Test func aCommandAndItsAnswerCrossTheWireWhole() throws {
    let command = try Self.read(Commands.whole).get()
    let list = ClaudeRequestList(requests: [
      ClaudeRequest(id: UUID(), command: command), ClaudeRequest(id: UUID(), questions: []),
    ])
    #expect(try DeviceClaudeRequestsWire.list(DeviceClaudeRequestsWire.line(list)) == list)
    for decision in [ClaudeDecision.allow, .deny(), .deny(words: "Use make instead.")] {
      let answer = ClaudeRequestAnswer(request: UUID(), tap: UUID(), decision: decision)
      #expect(try DeviceClaudeRequestsWire.answer(DeviceClaudeRequestsWire.line(answer)) == answer)
    }
  }

  @Test(arguments: [
    #""decision":"allow","words":"x""#, #""decision":"allow","choices":[]"#, #""decision":"always""#,
    #""decision":true"#, #""decision":"allow","words":null"#, #""words":"x""#,
  ])
  func anAnswerThatIsNotOneDecisionIsUnreadable(_ fields: String) {
    let line = #"{"request":"\#(UUID().uuidString)","tap":"\#(UUID().uuidString)",\#(fields)}"#
    #expect(throws: DecodingError.self) { try DeviceClaudeRequestsWire.answer(Data(line.utf8)) }
  }

  @Test func eachKindHasItsOwnSwitch() {
    let hook = FakeHookConnection()
    let onlyQuestions = Self.requests(questions: true, commands: false)
    #expect(!onlyQuestions.ask(id: UUID(), tab: Samples.tab, command: Commands.command, from: hook.connection))
    #expect(onlyQuestions.list(tab: Samples.tab, withCommands: true).isEmpty)
    #expect(onlyQuestions.mayAnswer && !onlyQuestions.mayAnswerCommands)
    let onlyCommands = Self.requests()
    let input = Samples.input(Samples.colour)
    #expect(!onlyCommands.ask(id: UUID(), tab: Samples.tab, input: input, from: hook.connection))
    #expect(onlyCommands.ask(id: UUID(), tab: Samples.tab, command: Commands.command, from: hook.connection))
    #expect(!onlyCommands.mayAnswer && onlyCommands.mayAnswerCommands)
    let neither = ClaudeRequests(isOn: { true })
    #expect(!neither.ask(id: UUID(), tab: Samples.tab, command: Commands.command, from: hook.connection))
  }

  @Test func onlyAnAppThatAsksIsShownACommand() {
    let requests = Self.requests(questions: true)
    let (question, command) = (UUID(), UUID())
    let hook = FakeHookConnection()
    #expect(requests.ask(id: command, tab: Samples.tab, command: Commands.command, from: hook.connection))
    #expect(
      requests.ask(id: question, tab: Samples.tab, input: Samples.input(Samples.colour), from: hook.connection))
    #expect(requests.list(tab: Samples.tab).map(\.id) == [question])
    #expect(requests.list(tab: Samples.tab, withCommands: true).map(\.id) == [command, question])
    #expect(requests.list(tab: Samples.tab, withCommands: true).first?.command == Commands.command)
    #expect(requests.list(tab: Samples.otherTab, withCommands: true).isEmpty)
  }

  @Test(arguments: [.allow, .deny(), .deny(words: "Use make instead.")] as [ClaudeDecision])
  func aDecisionReachesItsOwnHookOnce(_ decision: ClaudeDecision) {
    let requests = Self.requests()
    let (hook, otherHook) = (FakeHookConnection(), FakeHookConnection())
    let (first, second) = (UUID(), UUID())
    #expect(requests.ask(id: first, tab: Samples.tab, command: Commands.command, from: hook.connection))
    #expect(requests.ask(id: second, tab: Samples.tab, command: Commands.command, from: otherHook.connection))
    let answer = ClaudeRequestAnswer(request: first, tap: UUID(), decision: decision)
    #expect(requests.answer(answer, tab: Samples.otherTab) == .closed)
    #expect(requests.answer(answer, tab: Samples.tab) == .sent)
    #expect(requests.answer(answer, tab: Samples.tab) == .sent)
    let later = ClaudeRequestAnswer(request: first, tap: UUID(), decision: .allow)
    #expect(requests.answer(later, tab: Samples.tab) == .other)
    #expect(hook.answers == [answer])
    #expect(otherHook.answers.isEmpty)
    #expect(requests.list(tab: Samples.tab, withCommands: true).map(\.id) == [second])
  }

  @Test func anAnswerOfTheOtherKindFitsNothing() {
    let requests = Self.requests(questions: true)
    let (command, question) = (FakeHookConnection(), FakeHookConnection())
    let (commandID, questionID) = (UUID(), UUID())
    #expect(requests.ask(id: commandID, tab: Samples.tab, command: Commands.command, from: command.connection))
    #expect(
      requests.ask(id: questionID, tab: Samples.tab, input: Samples.input(Samples.colour), from: question.connection))
    #expect(requests.answer(.red(commandID), tab: Samples.tab) == .refused)
    let empty = ClaudeRequestAnswer(request: commandID, tap: UUID(), choices: [])
    #expect(requests.answer(empty, tab: Samples.tab) == .refused)
    let allow = ClaudeRequestAnswer(request: questionID, tap: UUID(), decision: .allow)
    #expect(requests.answer(allow, tab: Samples.tab) == .refused)
    for words in ["", " \n", "a\u{1B}[2J", String(repeating: "a", count: ClaudeChoice.longestOwn + 1)] {
      let deny = ClaudeRequestAnswer(request: commandID, tap: UUID(), decision: .deny(words: words))
      #expect(requests.answer(deny, tab: Samples.tab) == .refused)
    }
    #expect(command.answers.isEmpty && question.answers.isEmpty)
  }

  @Test func noCommandIsAllowedOnceTheSwitchIsOff() {
    var isOn = true
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { isOn })
    let (command, question) = (FakeHookConnection(), FakeHookConnection())
    let (commandID, questionID) = (UUID(), UUID())
    #expect(requests.ask(id: commandID, tab: Samples.tab, command: Commands.command, from: command.connection))
    #expect(
      requests.ask(id: questionID, tab: Samples.tab, input: Samples.input(Samples.colour), from: question.connection))
    isOn = false
    let allow = ClaudeRequestAnswer(request: commandID, tap: UUID(), decision: .allow)
    #expect(requests.answer(allow, tab: Samples.tab) == .closed)
    #expect(command.answers.isEmpty && command.wasClosed)
    #expect(requests.list(tab: Samples.tab, withCommands: true).map(\.id) == [questionID])
    #expect(!question.wasClosed)
    isOn = true
    #expect(requests.answer(allow, tab: Samples.tab) == .closed)
  }

  @Test(.timeLimit(.minutes(1))) func turningCommandsOffClosesOnlyCommandsAtOnce() async {
    await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.answersClaudeFromDevices) var answers
      @Shared(.allowsClaudesCommandsFromDevices) var allows
      #expect(!allows)
      $answers.withLock { $0 = true }
      let requests = ClaudeRequests.followingTheSwitches()
      let question = FakeHookConnection()
      #expect(!requests.ask(id: UUID(), tab: Samples.tab, command: Commands.command, from: question.connection))
      $allows.withLock { $0 = true }
      let (closed, close) = AsyncStream<Void>.makeStream()
      let command = ClaudeHookConnection(isThere: { true }, answer: { _ in }, close: { close.finish() })
      #expect(requests.ask(id: UUID(), tab: Samples.tab, command: Commands.command, from: command))
      #expect(
        requests.ask(id: UUID(), tab: Samples.tab, input: Samples.input(Samples.colour), from: question.connection))
      $allows.withLock { $0 = false }
      for await _ in closed {}
      #expect(!question.wasClosed)
      #expect(requests.mayAnswer && !requests.mayAnswerCommands)
    }
  }

  @Test func aPermissionIsNotToldBesideItsCard() {
    var now = ContinuousClock.now
    let waits = ClaudeWaits(now: { now })
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: "Bash: ls"),
      tab: Samples.tab)
    let waiting = ClaudeWaiting(kind: .permission, words: "Bash: ls")
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false) == waiting)
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false, permissions: .missing) == nil)
    now += ClaudeWaits.headStartOfTheHook
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false, permissions: .missing) == waiting)
    #expect(waits.waiting(tab: Samples.tab, hasRequest: true, permissions: .listed) == nil)
  }
}
