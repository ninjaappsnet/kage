import ArgumentParser
import Darwin
import Dispatch
import Foundation

extension HostCommand {
  /// Claude Code runs this when it asks a question or for permission to run a command or change a file, or waits with
  /// a plan (`ClaudeAnswersFolder`). It waits for an answer from a paired device and prints it. In every other case it
  /// leaves with status 0 and without a word, which is the only end that leaves Claude Code's own prompt as it was.
  struct ClaudeRequest: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "claude-request",
      abstract: "Wait for a paired device to answer what Claude asks. Claude Code starts it.",
      shouldDisplay: false
    )

    @Option(name: .long, help: "The seconds to wait at most.")
    var longest: Double = ClaudeRequestHook.longest

    func run() throws {
      signal(SIGPIPE, SIG_IGN)
      let hook = ClaudeRequestHook(
        input: ClaudeRequestHook.standardInput(), environment: ProcessInfo.processInfo.environment, longest: longest)
      guard let answer = hook?.answer() else { return }
      try FileHandle.standardOutput.write(contentsOf: answer + Data("\n".utf8))
    }
  }
}

nonisolated struct ClaudeRequestHook {
  /// Ends before Claude Code's own time limit for the hook (86,400 s in hooks.json), which would be a failure.
  static let longest: Double = 85_800
  private static let longestInput = 1 << 20
  private static let timeForTheState: Double = 1
  private static let timeForAKage = 2
  private static let look: Double = 0.5
  /// Claude Code's word for the permission mode in which it asks for everything that isn't allowed yet. In any other
  /// one an allowance may have no effect.
  private static let asksEachTime = "default"

  private nonisolated struct Event: Decodable {
    var hookEventName: String
    var toolName: String
    var agentID: String?
    var folder: String?

    private enum CodingKeys: String, CodingKey {
      case hookEventName = "hook_event_name"
      case toolName = "tool_name"
      case agentID = "agent_id"
      case folder = "cwd"
    }
  }

  private nonisolated enum Asked {
    case questions(ClaudeQuestions)
    /// Kage reads the command and refuses one it can't show whole.
    case command(folder: String)
    /// Kage reads the file and refuses a change it can't show whole, so it gets Claude Code's message as it came.
    case change(tool: String, message: String)
    /// Of Claude Code's message only the text goes to Kage, and while devices may approve plans the place of the plan's
    /// file, when the input can be handed back.
    case plan(ClaudePlan, file: String?)

    var kind: ClaudeRequestKind {
      switch self {
      case .questions: .question
      case .command: .command
      case .change: .change
      case .plan: .plan
      }
    }

    /// The tool Kage may call too long.
    var toolWithAWord: String? {
      switch self {
      case .questions, .command: nil
      case .change(let tool, _): tool
      case .plan: ClaudePlan.toolName
      }
    }

    /// Known here before Kage is asked, so that the text isn't sent.
    var isTooLong: Bool {
      if case .plan(let plan, _) = self { plan.isTooLong } else { false }
    }

    init?(_ event: Event, mode: String?, input: Data, message: Data) {
      switch event.toolName {
      case ClaudeQuestions.toolName:
        guard let questions = ClaudeQuestions(input: input) else { return nil }
        self = .questions(questions)
      case ClaudeCommand.toolName:
        guard mode == ClaudeRequestHook.asksEachTime, let folder = event.folder, folder.hasPrefix("/") else {
          return nil
        }
        self = .command(folder: folder)
      case let tool where ClaudeChange.toolNames.contains(tool):
        guard mode == ClaudeRequestHook.asksEachTime, let message = String(data: message, encoding: .utf8) else {
          return nil
        }
        self = .change(tool: tool, message: message)
      case ClaudePlan.toolName:
        guard mode == ClaudePlan.mode, let plan = ClaudePlan(input: input) else { return nil }
        self = .plan(plan, file: ClaudePlan.fileToApprove(input, of: message))
      default: return nil
      }
    }

    func isWaiting(_ state: ClaudeState) -> Bool {
      switch self {
      case .questions: state.waiting == .question
      case .command, .change, .plan: state.waiting == .permission
      }
    }

    func decision(_ answer: ClaudeRequestAnswer, input: Data) -> [String: Any]? {
      if let mode = answer.mode { return approval(in: mode, input: input) }
      return switch (self, answer.content) {
      case (.questions(let questions), .choices(let choices)):
        questions.answered(with: choices).flatMap { try? JSONSerialization.jsonObject(with: $0) }
          .map { ["behavior": "allow", "updatedInput": $0] }
      case (.command, .decision(.allow)), (.change, .decision(.allow)): ["behavior": "allow"]
      case (.command, .decision(.deny(let words))), (.change, .decision(.deny(let words))):
        ["behavior": "deny"].merging(words.map { ["message": $0] } ?? [:]) { $1 }
      case (.plan, _): ClaudePlan.words(in: answer.content).map { ["behavior": "deny", "message": $0] }
      default: nil
      }
    }

    private func approval(in mode: ClaudeModeAfterPlan, input: Data) -> [String: Any]? {
      guard case .plan(_, _?) = self, let input = try? JSONSerialization.jsonObject(with: input) else { return nil }
      let change = ["type": "setMode", "mode": mode.rawValue, "destination": "session"]
      return ["behavior": "allow", "updatedInput": input, "updatedPermissions": [change]]
    }

    func params(input: String) -> [String: String] {
      switch self {
      case .questions: ["input": input]
      case .command(let folder): ["input": input, "tool": ClaudeCommand.toolName, "folder": folder]
      case .change(let tool, let message): ["tool": tool, "message": message]
      case .plan(let plan, _): ["tool": ClaudePlan.toolName, "plan": plan.text]
      }
    }

    /// What Kage needs besides to let a device approve it.
    func paramsToApprove(version: String?) -> [String: String]? {
      guard case .plan(_, let file?) = self else { return nil }
      let version = version.flatMap { ClaudePlanApproval.isWholeVersion($0) ? $0 : nil }
      return [ClaudeRequestQuery.file: file].merging(version.map { [ClaudeRequestQuery.version: $0] } ?? [:]) { $1 }
    }
  }

  private nonisolated struct Kage {
    var socket: String
    /// Kage's name for what the tab's Claude waits for just now, when that is the prompt of this hook.
    var wait: String?
    var mayApprovePlans = false
  }

  private let id = UUID()
  private let asked: Asked
  private let input: String
  private let tab: UUID
  private let claude: pid_t
  private let folder: String
  private let environment: [String: String]
  private let longest: Double

  static func standardInput() -> Data? {
    guard let input = try? FileHandle.standardInput.read(upToCount: longestInput + 1), input.count <= longestInput
    else { return nil }
    return input
  }

  init?(input: Data?, environment: [String: String], longest: Double) {
    guard let input, let event = try? JSONDecoder().decode(Event.self, from: input),
      event.hookEventName == "PermissionRequest", event.agentID == nil,
      environment["CLAUDE_CODE_SESSION_ATTENDED"] == "1", environment["CLAUDE_CODE_ENTRYPOINT"] == "cli",
      let tab = environment["SUPACODE_SURFACE_ID"].flatMap(UUID.init(uuidString:)),
      let claude = environment["CLAUDE_PID"].flatMap(pid_t.init), claude > 0,
      let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any], let tool = json["tool_input"],
      JSONSerialization.isValidJSONObject(tool), let raw = try? JSONSerialization.data(withJSONObject: tool),
      let asked = Asked(event, mode: json["permission_mode"] as? String, input: raw, message: input),
      let text = String(data: raw, encoding: .utf8)
    else { return nil }
    self.asked = asked
    self.input = text
    self.tab = tab
    self.claude = claude
    self.environment = environment
    self.longest = longest
    folder =
      environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
      ?? (environment["HOME"] ?? NSHomeDirectory()) + "/.claude"
  }

  func answer() -> Data? {
    guard waitsForAnAnswer(), let kage = kageOfThisTerminal(), let reply = reply(of: kage),
      reply.request == id, let decision = asked.decision(reply, input: Data(input.utf8))
    else { return nil }
    let output: [String: Any] = ["hookEventName": "PermissionRequest", "decision": decision]
    return try? JSONSerialization.data(
      withJSONObject: ["hookSpecificOutput": output],
      options: reply.mode == nil ? [] : [.sortedKeys, .withoutEscapingSlashes])
  }

  private func waitsForAnAnswer() -> Bool {
    let end = Date(timeIntervalSinceNow: Self.timeForTheState)
    repeat {
      if ClaudeState.of(claude, in: folder).map(asked.isWaiting) == true { return true }
      Thread.sleep(forTimeInterval: 0.05)
    } while Date() < end
    return false
  }

  /// A state that can't be read for a moment says nothing.
  private var isOver: Bool {
    if kill(claude, 0) != 0, errno == ESRCH { return true }
    return ClaudeState.of(claude, in: folder).map { !$0.isWaiting } ?? false
  }

  /// Asked after Kage named its wait: the hook of an earlier prompt can still run when the next one is open.
  private var isOfTheOpenPrompt: Bool {
    guard let state = ClaudeState.of(claude, in: folder), asked.isWaiting(state),
      let own = ProcessIdentity.of(getpid())
    else { return false }
    return state.began(before: own)
  }

  private func kageOfThisTerminal() -> Kage? {
    let given = environment[KageSocketChoice.socketPathVariable].flatMap { $0.isEmpty ? nil : $0 }
    let others = KageSocketChoice.isPathOnly(environment) ? [] : (try? SocketDiscovery.listAll()) ?? []
    let mine = ([given].compactMap(\.self) + others.filter { $0 != given }).compactMap { socket -> Kage? in
      let params = ["surfaceID": tab.uuidString]
      let says = ClaudeRequestSocket.ask(.owner, at: socket, params, timeoutSeconds: Self.timeForAKage)
      guard let says, says[asked.kind.mayAnswer] == "1" else { return nil }
      return Kage(
        socket: socket, wait: says[ClaudeRequestQuery.wait],
        mayApprovePlans: says[ClaudeRequestQuery.mayApprovePlans] == "1")
    }
    guard mine.count == 1, var kage = mine.first else { return nil }
    if kage.wait != nil, !isOfTheOpenPrompt { kage.wait = nil }
    return kage
  }

  private func sayTooLong(to kage: Kage) {
    guard let tool = asked.toolWithAWord, let wait = kage.wait else { return }
    let params = ["surfaceID": tab.uuidString, "tool": tool, ClaudeRequestQuery.wait: wait]
    _ = ClaudeRequestSocket.ask(.tooLong, at: kage.socket, params, timeoutSeconds: Self.timeForAKage)
  }

  private nonisolated struct Question {
    var data: Data
    var canBeApproved = false
  }

  /// The place of a plan's file is left out where it doesn't fit, because the text goes first.
  private func question(to kage: Kage) -> Question? {
    let params = ["surfaceID": tab.uuidString, "id": id.uuidString].merging(asked.params(input: input)) { $1 }
    if kage.mayApprovePlans, let more = asked.paramsToApprove(version: ClaudeState.of(claude, in: folder)?.version),
      let whole = ClaudeRequestSocket.question(.ask, params.merging(more) { $1 }),
      whole.count <= ClaudeRequestQuery.mostBytes
    {
      return Question(data: whole, canBeApproved: true)
    }
    return ClaudeRequestSocket.question(.ask, params).map { Question(data: $0) }
  }

  private func reply(of kage: Kage) -> ClaudeRequestAnswer? {
    let replies = DispatchSemaphore(value: 0)
    let box = ReplyBox()
    guard let question = question(to: kage) else { return nil }
    guard !asked.isTooLong, question.data.count <= ClaudeRequestQuery.mostBytes else {
      sayTooLong(to: kage)
      return nil
    }
    Thread.detachNewThread {
      box.fill(ClaudeRequestSocket.send(question.data, to: kage.socket, timeoutSeconds: 0))
      replies.signal()
    }
    let end = DispatchTime.now() + longest
    while replies.wait(timeout: min(end, .now() + Self.look)) == .timedOut {
      if isOver || DispatchTime.now() >= end { return nil }
    }
    let reply = box.reply
    if reply?.refusal == ClaudeWaiting.Reason.changeTooLong.rawValue { sayTooLong(to: kage) }
    let answer = reply?.data?["json"].flatMap {
      try? JSONDecoder().decode(ClaudeRequestAnswer.self, from: Data($0.utf8))
    }
    return answer?.mode == nil || question.canBeApproved ? answer : nil
  }
}

nonisolated enum ClaudeRequestSocket {
  nonisolated struct Reply: Sendable {
    var data: [String: String]?
    var refusal: String?
  }

  static func ask(
    _ query: ClaudeRequestQuery, at socket: String, _ params: [String: String], timeoutSeconds: Int
  ) -> [String: String]? {
    question(query, params).flatMap { send($0, to: socket, timeoutSeconds: timeoutSeconds) }?.data
  }

  static func question(_ query: ClaudeRequestQuery, _ params: [String: String]) -> Data? {
    try? JSONSerialization.data(withJSONObject: params.merging(["query": query.rawValue]) { $1 })
  }

  static func send(_ question: Data, to socket: String, timeoutSeconds: Int) -> Reply? {
    guard
      let answer = try? SocketClient.sendAndReceiveData(
        to: socket, data: question, readTimeoutSeconds: timeoutSeconds),
      let json = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any]
    else { return nil }
    guard json["ok"] as? Bool == true else { return Reply(refusal: json["error"] as? String) }
    return Reply(data: (json["data"] as? [[String: String]])?.first)
  }
}

private nonisolated final class ReplyBox: @unchecked Sendable {
  private let lock = NSLock()
  private var value: ClaudeRequestSocket.Reply?

  var reply: ClaudeRequestSocket.Reply? { lock.withLock { value } }

  func fill(_ reply: ClaudeRequestSocket.Reply?) { lock.withLock { value = reply } }
}
