import ComposableArchitecture
import Darwin
import Foundation
import Sharing
import Testing

@testable import supacode

@MainActor
struct ClaudeRequestTests {
  private typealias Samples = ClaudeQuestionSamples

  private let hook = FakeHookConnection()
  private let otherHook = FakeHookConnection()
  private let colour = ClaudeQuestion(
    text: "Which colour?", header: "Colour",
    options: [.init(label: "Red", description: "Like a post box"), .init(label: "Blue", description: "Like the sea")],
    allowsSeveral: false)

  private static func ask(
    _ requests: ClaudeRequests, _ id: UUID = UUID(), tab: UUID = ClaudeQuestionSamples.tab,
    _ input: Data = ClaudeQuestionSamples.input(ClaudeQuestionSamples.colour), from hook: FakeHookConnection
  ) -> Bool {
    requests.ask(id: id, tab: tab, input: input, from: hook.connection)
  }

  @Test func questionsAreReadAsTheyWereHandedOver() throws {
    #expect(ClaudeQuestions(input: Samples.input(Samples.colour))?.questions == [colour])
    let both = try #require(ClaudeQuestions(input: Samples.input(Samples.fruit, Samples.colour))?.questions)
    #expect(both.map(\.header) == ["Fruit", "Colour"])
    #expect(both.map(\.allowsSeveral) == [true, false])
    let hidden = "a\u{202E}b\u{200B}c\n  d\u{7}"
    let asked: [String: Any] = [
      "question": hidden, "header": hidden, "multiSelect": false,
      "options": [["label": hidden, "description": hidden], ["label": "x", "description": ""]],
    ]
    let input = try JSONSerialization.data(withJSONObject: ["questions": [asked]])
    let question = try #require(ClaudeQuestions(input: input)?.questions.first)
    let words = [question.text, question.header, question.options[0].label, question.options[0].description]
    #expect(words == Array(repeating: hidden, count: 4))
  }

  @Test(arguments: [
    "", "[]", "{}", #"{"questions":[]}"#, #"{"questions":{}}"#, #"{"questions":[{}]}"#,
    #"{"questions":[\#(ClaudeQuestionSamples.colour)],"plan":"x"}"#,
    #"{"questions":[\#(ClaudeQuestionSamples.colour)],"title":"x"}"#,
    #"{"questions":[\#(ClaudeQuestionSamples.colour)],"answers":{"Which colour?":"Red"}}"#,
    #"{"questions":[\#(ClaudeQuestionSamples.colour),\#(ClaudeQuestionSamples.colour)]}"#,
    #"{"questions":[{"question":"q","header":"h","multiSelect":false,"kind":"text","options":[]}]}"#,
    #"{"questions":[{"question":"q","header":"h","multiSelect":false,"options":[]}]}"#,
    #"{"questions":[{"question":"q","header":"h","multiSelect":1,"options":[{"label":"a","description":"b"}]}]}"#,
    #"{"questions":[{"question":" ","header":"h","multiSelect":false,"options":[{"label":"a","description":"b"}]}]}"#,
    #"{"questions":[{"question":"q","header":"h","multiSelect":false,"options":[{"label":"a"}]}]}"#,
    #"{"questions":[{"question":"q","header":"h","multiSelect":false,"options":[{"label":"","description":"b"}]}]}"#,
    #"{"questions":[{"question":"q","header":"h","multiSelect":false,"options":["a"]}]}"#,
    """
    {"questions":[{"question":"q","header":"h","multiSelect":false,
    "options":[{"label":"a","description":"b","preview":"p"}]}]}
    """,
    """
    {"questions":[{"question":"q","header":"h","multiSelect":false,
    "options":[{"label":"a","description":"b"},{"label":"a","description":"c"}]}]}
    """,
  ])
  func anythingKageDoesNotKnowIsNoQuestion(_ input: String) {
    #expect(ClaudeQuestions(input: Data(input.utf8)) == nil)
  }

  @Test func whatIsNotShownDoesNotHideAQuestion() throws {
    let input = Data(#"{"questions":[\#(Samples.colour)],"metadata":{"source":"remember"}}"#.utf8)
    #expect(ClaudeQuestions(input: input)?.questions == [colour])
  }

  @Test func severalAreAllowedOnlyWhereClaudeSaysSo() {
    let input = Data(#"{"questions":[{"question":"q","header":"h","options":[{"label":"a","description":"b"}]}]}"#.utf8)
    #expect(ClaudeQuestions(input: input)?.questions.map(\.allowsSeveral) == [false])
  }

  @Test func claudeIsGivenItsOwnInputWithTheAnswers() throws {
    let input = Data(#"{"questions":[\#(Samples.colour),\#(Samples.fruit)],"metadata":{"source":"x"}}"#.utf8)
    let questions = try #require(ClaudeQuestions(input: input))
    let choices = [
      ClaudeChoice(own: "Grün,\n\"like\" grass"), ClaudeChoice(labels: ["Plum", "Apple"], own: "Fig"),
    ]
    let answered = try #require(questions.answered(with: choices))
    let json = try #require(try JSONSerialization.jsonObject(with: answered) as? NSDictionary)
    var expected = try #require(try JSONSerialization.jsonObject(with: input) as? [String: Any])
    let answers: [String: Any] = [
      "Which colour?": "Grün,\n\"like\" grass", "Which fruit?": ["Apple", "Plum", "Fig"],
    ]
    expected["answers"] = answers
    #expect(json == expected as NSDictionary)
    let one = try #require(ClaudeQuestions(input: Samples.input(Samples.fruit)))
    let single = try #require(one.answered(with: [ClaudeChoice(labels: ["Pear"])]))
    let pear = try #require(try JSONSerialization.jsonObject(with: single) as? [String: Any])["answers"]
    #expect(pear as? [String: [String]] == ["Which fruit?": ["Pear"]])
  }

  @Test(arguments: [
    [], [ClaudeChoice(labels: ["Red"])],
    [ClaudeChoice(labels: ["Red"]), ClaudeChoice(labels: ["Pear"]), ClaudeChoice(labels: ["Pear"])],
    [ClaudeChoice(labels: ["Red"]), ClaudeChoice()], [ClaudeChoice(), ClaudeChoice(labels: ["Pear"])],
    [ClaudeChoice(labels: ["Red", "Blue"]), ClaudeChoice(labels: ["Pear"])],
    [ClaudeChoice(labels: ["Red"], own: "Green"), ClaudeChoice(labels: ["Pear"])],
    [ClaudeChoice(labels: ["red"]), ClaudeChoice(labels: ["Pear"])],
    [ClaudeChoice(labels: ["Pear"]), ClaudeChoice(labels: ["Red"])],
    [ClaudeChoice(own: " \n"), ClaudeChoice(labels: ["Pear"])],
    [ClaudeChoice(own: "a\u{1B}[2J"), ClaudeChoice(labels: ["Pear"])],
    [ClaudeChoice(own: String(repeating: "a", count: ClaudeChoice.longestOwn + 1)), ClaudeChoice(labels: ["Pear"])],
    [ClaudeChoice(labels: ["Red"]), ClaudeChoice(labels: ["Pear", "Pear"])],
  ])
  func anAnswerThatDoesNotFitIsNone(_ choices: [ClaudeChoice]) throws {
    let questions = try #require(ClaudeQuestions(input: Samples.input(Samples.colour, Samples.fruit)))
    #expect(questions.answered(with: choices) == nil)
    let requests = ClaudeRequests(isOn: { true })
    let id = UUID()
    #expect(Self.ask(requests, id, Samples.input(Samples.colour, Samples.fruit), from: hook))
    let answer = ClaudeRequestAnswer(request: id, tap: UUID(), choices: choices)
    #expect(requests.answer(answer, tab: Samples.tab) == .refused)
    #expect(hook.answers.isEmpty && !hook.wasClosed)
    #expect(requests.list(tab: Samples.tab).map(\.id) == [id])
  }

  @Test func anAnswerReachesItsOwnRequestOnce() {
    let requests = ClaudeRequests(isOn: { true })
    let (first, second) = (UUID(), UUID())
    #expect(Self.ask(requests, first, from: hook))
    #expect(Self.ask(requests, second, from: otherHook))
    #expect(requests.list(tab: Samples.tab).map(\.id) == [first, second])
    let answer = ClaudeRequestAnswer.red(first)
    #expect(requests.answer(answer, tab: Samples.tab) == .sent)
    #expect(hook.answers == [answer])
    #expect(otherHook.answers.isEmpty && !otherHook.wasClosed)
    #expect(requests.list(tab: Samples.tab).map(\.id) == [second])
    #expect(requests.answer(answer, tab: Samples.tab) == .sent)
    #expect(requests.answer(.red(first), tab: Samples.tab) == .other)
    #expect(hook.answers == [answer])
    #expect(otherHook.answers.isEmpty)
  }

  @Test func anIdIsGivenOnlyOnce() {
    let requests = ClaudeRequests(isOn: { true })
    let id = UUID()
    #expect(Self.ask(requests, id, from: hook))
    #expect(!Self.ask(requests, id, from: otherHook))
    #expect(requests.answer(.red(id), tab: Samples.tab) == .sent)
    #expect(!Self.ask(requests, id, from: otherHook))
    #expect(otherHook.answers.isEmpty)
    #expect(requests.list(tab: Samples.tab).isEmpty)
  }

  @Test func aRequestLeavesWithItsHook() {
    let requests = ClaudeRequests(isOn: { true })
    let (first, second) = (UUID(), UUID())
    #expect(Self.ask(requests, first, from: hook))
    #expect(Self.ask(requests, second, from: otherHook))
    hook.isThere = false
    #expect(requests.answer(.red(first), tab: Samples.tab) == .closed)
    #expect(hook.answers.isEmpty && hook.wasClosed)
    otherHook.isThere = false
    #expect(requests.list(tab: Samples.tab).isEmpty)
    #expect(otherHook.wasClosed)
  }

  @Test func aRequestBelongsToItsTab() {
    let requests = ClaudeRequests(isOn: { true })
    let id = UUID()
    #expect(Self.ask(requests, id, from: hook))
    #expect(requests.list(tab: Samples.otherTab).isEmpty)
    #expect(requests.answer(.red(id), tab: Samples.otherTab) == .closed)
    #expect(requests.answer(.red(UUID()), tab: Samples.tab) == .closed)
    #expect(hook.answers.isEmpty && !hook.wasClosed)
  }

  @Test func anUnknownFormIsNotKept() {
    let requests = ClaudeRequests(isOn: { true })
    #expect(!Self.ask(requests, UUID(), Data("{}".utf8), from: hook))
    #expect(requests.list(tab: Samples.tab).isEmpty)
  }

  @Test func offIsOffAtOnce() {
    var isOn = true
    let requests = ClaudeRequests(isOn: { isOn })
    let id = UUID()
    #expect(Self.ask(requests, id, from: hook))
    isOn = false
    requests.closeAll()
    #expect(hook.wasClosed && hook.answers.isEmpty)
    #expect(!Self.ask(requests, from: otherHook))
    isOn = true
    #expect(requests.answer(.red(id), tab: Samples.tab) == .closed)
    #expect(Self.ask(requests, from: otherHook))
  }

  @Test(.timeLimit(.minutes(1))) func turningTheSwitchOffClosesWhatIsOpen() async {
    await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.answersClaudeFromDevices) var isOn
      $isOn.withLock { $0 = true }
      let requests = ClaudeRequests.followingTheSwitches()
      let (closed, close) = AsyncStream<Void>.makeStream()
      let connection = ClaudeHookConnection(isThere: { true }, answer: { _ in }, close: { close.finish() })
      let input = Samples.input(Samples.colour)
      #expect(requests.ask(id: UUID(), tab: Samples.tab, input: input, from: connection))
      $isOn.withLock { $0 = false }
      for await _ in closed {}
      #expect(!requests.mayAnswer)
    }
  }

  @Test func offAnswersNothingThatIsStillOpen() {
    var isOn = true
    let requests = ClaudeRequests(isOn: { isOn })
    let id = UUID()
    #expect(Self.ask(requests, id, from: hook))
    isOn = false
    #expect(requests.answer(.red(id), tab: Samples.tab) == .closed)
    #expect(hook.answers.isEmpty)
    #expect(requests.list(tab: Samples.tab).isEmpty)
  }

  @Test func aConnectionKnowsWhetherItsHookIsThere() throws {
    var ends: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
    var noSignal: Int32 = 1
    setsockopt(ends[0], SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
    let connection = ClaudeHookConnection(clientFD: ends[0])
    #expect(connection.isThere())
    shutdown(ends[1], SHUT_WR)
    #expect(connection.isThere())
    close(ends[1])
    #expect(!connection.isThere())
    connection.close()
    #expect(fcntl(ends[0], F_GETFD) == -1)
  }
}

@MainActor
extension ClaudeRequestTests {
  private static func blocked(
    _ kind: ProgramStatusReport.Kind?, _ words: String? = "Bash: ls -l", id: String = "", app: String? = "claude-code"
  ) -> ProgramStatusReport {
    ProgramStatusReport(state: .blocked, id: id, kind: kind, app: app, message: words)
  }

  @Test(
    arguments: [(.permission, .permission), (.auth, .other), (nil, .other)]
      as [(ProgramStatusReport.Kind?, ClaudeWaiting.Kind)])
  func whatClaudeWaitsForIsToldInItsOwnWords(_ told: ProgramStatusReport.Kind?, _ kind: ClaudeWaiting.Kind) {
    let waits = ClaudeWaits()
    waits.report(Self.blocked(told), tab: Samples.tab)
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false) == ClaudeWaiting(kind: kind, words: "Bash: ls -l"))
    #expect(waits.waiting(tab: Samples.tab, hasRequest: true) == ClaudeWaiting(kind: kind, words: "Bash: ls -l"))
    #expect(waits.waiting(tab: Samples.otherTab, hasRequest: false) == nil)
  }

  @Test func aQuestionOfTheHookIsNotToldTwice() {
    var now = ContinuousClock.now
    let waits = ClaudeWaits(now: { now })
    waits.report(Self.blocked(.question, "Which colour?"), tab: Samples.tab)
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false) == nil)
    now += ClaudeWaits.headStartOfTheHook
    #expect(waits.waiting(tab: Samples.tab, hasRequest: true) == nil)
    let waiting = ClaudeWaiting(kind: .question, words: "Which colour?")
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false) == waiting)
  }

  @Test func aWaitEndsWithTheNextReport() {
    let waits = ClaudeWaits()
    let states: [ProgramStatusReport.State] = [.working, .idle, .done, .error, .clear]
    let reports = states.map { ProgramStatusReport(state: $0, app: "claude-code") }
    for report in reports + [Self.blocked(.permission, app: "codex")] {
      waits.report(Self.blocked(.permission), tab: Samples.tab)
      #expect(waits.waiting(tab: Samples.tab, hasRequest: false) != nil)
      waits.report(report, tab: Samples.tab)
      #expect(waits.waiting(tab: Samples.tab, hasRequest: false) == nil)
    }
    waits.report(Self.blocked(.permission), tab: Samples.tab)
    waits.promptReturned(tab: Samples.tab)
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false) == nil)
  }

  @Test func aHelpersRecordChangesNothing() {
    let waits = ClaudeWaits()
    waits.report(Self.blocked(.permission, id: "helper"), tab: Samples.tab)
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false) == nil)
    waits.report(Self.blocked(.permission), tab: Samples.tab)
    waits.report(ProgramStatusReport(state: .working, id: "helper"), tab: Samples.tab)
    #expect(waits.waiting(tab: Samples.tab, hasRequest: false) != nil)
  }
}
