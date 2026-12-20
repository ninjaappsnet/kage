import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateAnswerTests {
  private typealias Samples = ClaudeQuestionSamples

  nonisolated private static let session = "supa-" + Samples.tab.uuidString.lowercased()

  nonisolated private static func gate(
    _ socket: String, session: String = session, answerWithin: Int32 = 10_000,
    find: @escaping @Sendable () -> (any WaitingClaude)? = { nil }, input: Int32, output: Int32
  ) -> HostGateClaudeRequests {
    HostGateClaudeRequests(
      session: session, kage: { TestKageSocket.ask($0, at: socket, $1) }, claude: ClaudeStateWatch(find: find),
      input: input, output: output, look: 20, answerWithin: answerWithin)
  }

  private static func listing(_ socket: String) -> GateHandlerRun {
    GateHandlerRun { input, output in
      try gate(socket, input: input, output: output).serveList()
      return nil
    }
  }

  private static func answering(_ socket: String, session: String = session, answerWithin: Int32 = 10_000)
    -> GateHandlerRun
  {
    GateHandlerRun { input, output in
      try gate(socket, session: session, answerWithin: answerWithin, input: input, output: output).takeAnswer()
    }
  }

  private static func lists(_ run: GateHandlerRun) throws -> [ClaudeRequestList] {
    try run.lines.value.map(DeviceClaudeRequestsWire.list)
  }

  private static func send(_ answer: ClaudeRequestAnswer, to socket: String) async throws -> ClaudeAnswerReply? {
    let run = answering(socket)
    run.send(try DeviceClaudeRequestsWire.line(answer))
    let result = await run.result()
    #expect(await run.waits(for: 1))
    let reply = try run.lines.value.first.map(DeviceClaudeRequestsWire.reply)
    #expect(try result?.get() == reply)
    return reply
  }

  private static func ask(
    _ bench: ClaudeHookBench, from hook: FakeHookConnection, tab: UUID = Samples.tab,
    _ input: Data = Samples.input(Samples.colour)
  ) -> UUID {
    let id = UUID()
    #expect(bench.requests.ask(id: id, tab: tab, input: input, from: hook.connection))
    return id
  }

  @Test(.timeLimit(.minutes(1))) func everyQuestionOfTheTabIsListedWholeWhileItIsOpen() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let socket = bench.folder.socketOfThisProcess
    let (first, second) = (FakeHookConnection(), FakeHookConnection())
    let input = Samples.input(Samples.colour, Samples.fruit)
    let firstID = Self.ask(bench, from: first, input)
    _ = Self.ask(bench, from: FakeHookConnection(), tab: Samples.otherTab)
    let run = Self.listing(socket)
    #expect(await run.waits(for: 1))
    let questions = try #require(ClaudeQuestions(input: input)?.questions)
    #expect(try Self.lists(run) == [ClaudeRequestList(requests: [ClaudeRequest(id: firstID, questions: questions)])])
    let secondID = Self.ask(bench, from: second)
    #expect(await run.waits(for: 2))
    #expect(try Self.lists(run).last?.requests.map(\.id) == [firstID, secondID])
    first.isThere = false
    #expect(await run.waits(for: 3))
    #expect(try Self.lists(run).last?.requests.map(\.id) == [secondID])
    run.closeInput()
    #expect(try await run.result()?.get() == nil)
    #expect(run.lines.value.count == 3)
  }

  @Test func aListIsSentOnlyWhenItChanged() {
    var lists = DeviceClaudeRequests()
    let start = ContinuousClock.now
    let one = ClaudeRequestList(requests: [ClaudeRequest(id: UUID(), questions: [])])
    #expect(lists.next(ClaudeRequestList(), stateSays: nil, at: start) == ClaudeRequestList())
    #expect(lists.next(ClaudeRequestList(), stateSays: nil, at: start + .seconds(1)) == nil)
    #expect(lists.next(one, stateSays: nil, at: start + .seconds(2)) == one)
    #expect(lists.next(one, stateSays: .question, at: start + .seconds(9)) == nil)
    #expect(lists.next(ClaudeRequestList(), stateSays: nil, at: start + .seconds(10)) == ClaudeRequestList())
  }

  @Test func whatOnlyTheStateFileSaysIsToldAfterKageHadTimeToHearIt() {
    var lists = DeviceClaudeRequests()
    let start = ContinuousClock.now
    let permission = ClaudeRequestList(waiting: ClaudeWaiting(kind: .permission))
    #expect(lists.next(ClaudeRequestList(), stateSays: .permission, at: start) == ClaudeRequestList())
    #expect(lists.next(ClaudeRequestList(), stateSays: .permission, at: start + .milliseconds(1_999)) == nil)
    #expect(lists.next(ClaudeRequestList(), stateSays: .permission, at: start + .seconds(2)) == permission)
    let heard = ClaudeRequestList(waiting: ClaudeWaiting(kind: .permission, words: "Bash: ls"))
    #expect(lists.next(heard, stateSays: .permission, at: start + .seconds(3)) == heard)
    #expect(lists.next(ClaudeRequestList(), stateSays: nil, at: start + .seconds(4)) == ClaudeRequestList())
    #expect(lists.next(ClaudeRequestList(), stateSays: .question, at: start + .seconds(5)) == nil)
    #expect(lists.next(ClaudeRequestList(), stateSays: .question, at: start + .seconds(6)) == nil)
    let question = ClaudeRequestList(waiting: ClaudeWaiting(kind: .question))
    #expect(lists.next(ClaudeRequestList(), stateSays: .question, at: start + .seconds(7)) == question)
  }

  @Test func claudeIsLookedForAgainOnlyEveryFewSecondsAndOnlyWhenItIsGone() {
    let claude = FakeWaitingClaude()
    let searches = LockIsolated(0)
    let found = LockIsolated<FakeWaitingClaude?>(nil)
    var watch = ClaudeStateWatch {
      searches.withValue { $0 += 1 }
      return found.value
    }
    let start = ContinuousClock.now
    #expect(watch.stateSays(at: start) == nil)
    found.setValue(claude)
    claude.says.setValue(.permission)
    #expect(watch.stateSays(at: start + .milliseconds(2_999)) == nil)
    #expect(watch.stateSays(at: start + .seconds(3)) == .permission)
    #expect(watch.stateSays(at: start + .seconds(60)) == .permission)
    #expect(searches.value == 2)
    claude.running.setValue(false)
    found.setValue(nil)
    #expect(watch.stateSays(at: start + .seconds(61)) == nil)
    #expect(searches.value == 3)
  }

  @Test(.timeLimit(.minutes(1))) func withoutKageTheListEndsWithNothingSaid() async throws {
    let bench = try ClaudeHookBench(runsKage: false)
    defer { bench.remove() }
    let run = Self.listing(bench.folder.socketOfThisProcess)
    #expect(await run.result() == .failure(.kageNotRunning))
    #expect(run.lines.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func bytesWhileListingAreRefused() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let run = Self.listing(bench.folder.socketOfThisProcess)
    #expect(await run.waits(for: 1))
    run.send(Data("x".utf8))
    #expect(await run.result() == .failure(.malformed))
  }

  @Test(.timeLimit(.minutes(1))) func theAnswerReachesTheRequestItNamesAndNoOther() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let socket = bench.folder.socketOfThisProcess
    let (first, second) = (FakeHookConnection(), FakeHookConnection())
    let firstID = Self.ask(bench, from: first)
    let secondID = Self.ask(bench, from: second)
    let answer = ClaudeRequestAnswer.red(firstID)
    #expect(try await Self.send(answer, to: socket) == .sent)
    #expect(first.answers == [answer])
    #expect(second.answers.isEmpty)
    #expect(try await Self.send(answer, to: socket) == .sent)
    #expect(try await Self.send(.red(firstID), to: socket) == .other)
    #expect(first.answers == [answer])
    second.isThere = false
    #expect(try await Self.send(.red(secondID), to: socket) == .closed)
    #expect(second.answers.isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func anAnswerForAnotherTabOrAnotherFormIsNotHandedOver() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let socket = bench.folder.socketOfThisProcess
    let (here, elsewhere) = (FakeHookConnection(), FakeHookConnection())
    let id = Self.ask(bench, from: here)
    let otherID = Self.ask(bench, from: elsewhere, tab: Samples.otherTab)
    #expect(try await Self.send(.red(otherID), to: socket) == .closed)
    let green = ClaudeRequestAnswer(request: id, tap: UUID(), choices: [ClaudeChoice(labels: ["Green"])])
    #expect(try await Self.send(green, to: socket) == .refused)
    #expect(here.answers.isEmpty && elsewhere.answers.isEmpty)
    #expect(bench.requests.list(tab: Samples.tab).map(\.id) == [id])
  }

  @Test(.timeLimit(.minutes(1))) func whatIsNotOneWholeAnswerLineAsksNobody() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let socket = bench.folder.socketOfThisProcess
    let hook = FakeHookConnection()
    let id = Self.ask(bench, from: hook)
    let line = try DeviceClaudeRequestsWire.line(ClaudeRequestAnswer.red(id))
    let long = Data(repeating: UInt8(ascii: " "), count: DeviceClaudeRequestsWire.longestLine + 1) + line
    for input in [Data(), Data("{}\n".utf8), line.dropLast(), line + Data("x".utf8), line + line, long] {
      let run = Self.answering(socket)
      run.send(input)
      run.closeInput()
      #expect(await run.result() == .failure(.malformed))
      #expect(run.lines.value.isEmpty)
    }
    let quiet = Self.answering(socket, answerWithin: 50)
    #expect(await quiet.result() == .failure(.malformed))
    quiet.closeInput()
    for session in ["supa-not-a-tab", "zmx-" + Samples.tab.uuidString, Samples.tab.uuidString] {
      let run = Self.answering(socket, session: session)
      run.send(line)
      #expect(await run.result() == .failure(.malformed))
    }
    #expect(hook.answers.isEmpty)
    #expect(!bench.received.value.contains(ClaudeRequestQuery.answer.rawValue))
  }

  @Test(.timeLimit(.minutes(1))) func anAnswerKageTookWithoutSayingSoGetsNoReply() async throws {
    let asked = LockIsolated<[[String: String]]>([])
    let run = GateHandlerRun { input, output in
      try HostGateClaudeRequests(
        session: Self.session,
        kage: { query, params in
          asked.withValue { $0.append(params.merging(["query": query.rawValue]) { $1 }) }
          return nil
        },
        claude: ClaudeStateWatch { nil }, input: input, output: output
      ).takeAnswer()
    }
    run.send(try DeviceClaudeRequestsWire.line(ClaudeRequestAnswer.red(UUID())))
    #expect(await run.result() == .failure(.failed))
    #expect(run.lines.value.isEmpty)
    #expect(asked.value.map { $0["query"] } == [ClaudeRequestQuery.answer.rawValue])
    #expect(asked.value.first?["surfaceID"] == Samples.tab.uuidString)
  }

  @Test(.timeLimit(.minutes(1))) func aPermissionOnlyTheStateFileKnowsIsListedWithNothingToAnswer() async throws {
    let bench = try ClaudeHookBench()
    defer { bench.remove() }
    let socket = bench.folder.socketOfThisProcess
    let claude = FakeWaitingClaude()
    claude.says.setValue(.permission)
    let clock = LockIsolated(ContinuousClock.now)
    let run = GateHandlerRun { input, output in
      var gate = Self.gate(socket, find: { claude }, input: input, output: output)
      gate.now = {
        clock.withValue { $0 += .milliseconds(500) }
        return clock.value
      }
      try gate.serveList()
      return nil
    }
    #expect(await run.waits(for: 2))
    #expect(try Self.lists(run) == [ClaudeRequestList(), ClaudeRequestList(waiting: ClaudeWaiting(kind: .permission))])
    run.closeInput()
    #expect(try await run.result()?.get() == nil)
  }
}
