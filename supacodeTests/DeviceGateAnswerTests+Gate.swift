import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

extension DeviceGateAnswerTests {
  nonisolated private static let tabOfTheSession = "2B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A33"

  nonisolated private static func command(_ action: String, _ session: String = DeviceGateHost.session) -> String {
    "kage1 \(action) \(session)"
  }

  nonisolated private static func answerLine(own words: String = "made-up words") throws -> Data {
    try DeviceClaudeRequestsWire.line(
      ClaudeRequestAnswer(request: UUID(), tap: UUID(), choices: [ClaudeChoice(labels: ["Red"], own: words)]))
  }

  private static func asked(_ host: DeviceGateHost) -> [String] {
    host.queries.value.compactMap { $0["resource"] }.filter { $0.hasPrefix("claude-") }
  }

  @Test func listsAreForTheViewKeyAndAnswersForTheTypingKey() throws {
    for (action, access) in [("requests", DeviceAccess.view), ("answer", .typing)] {
      let command = Self.command(action)
      let request = try DeviceGateRequest.parse(command).get()
      #expect(request.action.rawValue == action)
      #expect(request.action.neededAccess == access)
      #expect(request.target == DeviceGateHost.session)
      #expect(request.command == command)
      for wrong in [Self.command(action, "supa-not-a-tab"), "kage1 \(action)", command + " more"] {
        #expect(DeviceGateRequest.parse(wrong) == .failure(.malformed), "\(wrong)")
      }
    }
  }

  @Test(.timeLimit(.minutes(1))) func theViewKeyCantAnswer() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    host.replies.withValue { $0[ClaudeRequestQuery.answer.rawValue] = ["reply": "sent"] }
    let run = try await host.gate(Self.command("answer"), as: device, .view, input: try Self.answerLine())
    #expect(run.status == 77, "\(run)")
    #expect(run.error.contains(DeviceGateRefusal.needsTypingKey.message), "\(run)")
    #expect(run.output.isEmpty)
    #expect(Self.asked(host).isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func aSessionKageDoesntListOrNoDaemonServesIsRefused() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    host.replies.withValue {
      $0[ClaudeRequestQuery.answer.rawValue] = ["reply": "sent"]
      $0[ClaudeRequestQuery.list.rawValue] = ["json": #"{"requests":[]}"#]
    }
    try await host.startSession(DeviceGateHost.unlistedSession)
    for session in [DeviceGateHost.unlistedSession, DeviceGateHost.session] {
      for (action, access) in [("requests", DeviceAccess.view), ("answer", .typing)] {
        let run = try await host.gate(Self.command(action, session), as: device, access, input: try Self.answerLine())
        #expect(run.status == 77, "\(action) \(session) \(run)")
        #expect(run.error.contains(DeviceGateRefusal.unknownTarget.message), "\(action) \(session) \(run)")
        #expect(run.output.isEmpty)
      }
    }
    #expect(Self.asked(host).isEmpty)
  }

  @Test(.timeLimit(.minutes(1))) func theAnswerGoesToKageAndTheLogNamesOnlyTheActionAndTheSession() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    host.replies.withValue { $0[ClaudeRequestQuery.answer.rawValue] = ["reply": "sent"] }
    let line = try Self.answerLine(own: "words only Claude may read")
    let run = try await host.gate(Self.command("answer"), as: device, .typing, input: line)
    #expect(run.status == 0, "\(run)")
    #expect(try DeviceClaudeRequestsWire.reply(Data(run.output.utf8)) == .sent)
    let asked = try #require(host.queries.value.first { $0["resource"] == ClaudeRequestQuery.answer.rawValue })
    #expect(asked["surfaceID"] == Self.tabOfTheSession)
    let answer = try DeviceClaudeRequestsWire.answer(Data(try #require(asked["answer"]).utf8))
    #expect(answer == (try DeviceClaudeRequestsWire.answer(line.dropLast())))
    let entries = try host.logEntries().filter { $0.event != .connected }
    #expect(entries.map(\.action) == ["answer"])
    #expect(entries.map(\.target) == [DeviceGateHost.session])
    let log = try host.logText()
    for secret in ["words only Claude may read", "Red"] { #expect(!log.contains(secret), "the log holds \(secret)") }
    for id in [answer.request, answer.tap] { #expect(!log.lowercased().contains(id.uuidString.lowercased())) }
  }

  @Test(.timeLimit(.minutes(1)))
  func anAnswerKageDidntHandOverIsLoggedAsRefusedAndOnlyKagesReplyGoesBack() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    for reply in [ClaudeAnswerReply.closed, .other, .refused] {
      host.replies.withValue { $0[ClaudeRequestQuery.answer.rawValue] = ["reply": reply.rawValue] }
      let run = try await host.gate(Self.command("answer"), as: device, .typing, input: try Self.answerLine())
      #expect(run.status == 0, "\(run)")
      #expect(try DeviceClaudeRequestsWire.reply(Data(run.output.utf8)) == reply)
      #expect(
        try host.logEntries().last.map { [$0.event.rawValue, $0.action, $0.reason] } == [
          "refused", "answer", reply.rawValue,
        ])
    }
    host.replies.withValue { $0[ClaudeRequestQuery.answer.rawValue] = nil }
    let silent = try await host.gate(Self.command("answer"), as: device, .typing, input: try Self.answerLine())
    #expect(silent.status != 0, "\(silent)")
    #expect(silent.output.isEmpty, "a reply nobody gave: \(silent)")
  }

  @Test(.timeLimit(.minutes(1))) func theListOfTheTabGoesToTheViewKeyWhole() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try await host.startSession()
    let questions = try #require(
      ClaudeQuestions(input: ClaudeQuestionSamples.input(ClaudeQuestionSamples.colour, ClaudeQuestionSamples.fruit))?
        .questions)
    let list = ClaudeRequestList(requests: [ClaudeRequest(id: UUID(), questions: questions)])
    let json = try #require(String(data: try JSONEncoder().encode(list), encoding: .utf8))
    host.replies.withValue { $0[ClaudeRequestQuery.list.rawValue] = ["json": json] }
    let stream = try host.openGate(Self.command("requests"), as: device, .view)
    defer { stream.stop() }
    #expect(await stream.waits(for: "Which fruit?"))
    let line = try #require(stream.bytes.split(separator: UInt8(ascii: "\n")).first)
    #expect(try DeviceClaudeRequestsWire.list(Data(line)) == list)
    #expect(
      host.queries.value.first { $0["resource"] == ClaudeRequestQuery.list.rawValue }?["surfaceID"]
        == Self.tabOfTheSession)
    try stream.closeInput()
    #expect(await stream.exitStatus() == 0)
    #expect(try host.logEntries().filter { $0.event == .action }.map(\.action) == ["requests"])
  }

  @Test(.timeLimit(.minutes(2))) func aPromptOnlyClaudesStateFileTellsIsListedWithNothingToAnswer() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let claudes = SessionClaudes(host: host)
    let line = try await claudes.claude()
    try await claudes.run(line.text)
    let pid = try await claudes.pid(line.started)
    let claude = try claudes.talks(pid)
    let state: [String: Any] = [
      "pid": Int(pid), "sessionId": FakeClaude.first, "status": "waiting", "waitingFor": "permission prompt",
    ]
    try JSONSerialization.data(withJSONObject: state)
      .write(to: claude.folder.appending(path: "sessions/\(pid).json"), options: .atomic)
    host.lists(nil)
    host.replies.withValue { $0[ClaudeRequestQuery.list.rawValue] = ["json": #"{"requests":[]}"#] }
    var stream = try host.openGate(Self.command("requests"), as: device, .view)
    defer { stream.stop() }
    let kageNotRunning: Int32 = 69
    while await !stream.waits(for: "permission"), await stream.exitStatus() == kageNotRunning {
      stream = try host.openGate(Self.command("requests"), as: device, .view)
    }
    let lists = try stream.bytes.split(separator: UInt8(ascii: "\n")).map {
      try DeviceClaudeRequestsWire.list(Data($0))
    }
    #expect(lists == [ClaudeRequestList(), ClaudeRequestList(waiting: ClaudeWaiting(kind: .permission))])
  }
}
