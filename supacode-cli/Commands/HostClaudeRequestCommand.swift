import ArgumentParser
import Darwin
import Dispatch
import Foundation

extension HostCommand {
  /// Claude Code runs this when it asks a question or for permission to run a command or change a file
  /// (`ClaudeAnswersFolder`). It waits for an answer from a paired device and prints it. In every other case it leaves
  /// with status 0 and without a word, which is the only end that leaves Claude Code's own prompt as it was.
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

    var kind: ClaudeRequestKind {
      switch self {
      case .questions: .question
      case .command: .command
      case .change: .change
      }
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
      default: return nil
      }
    }

    func isWaiting(_ state: ClaudeState) -> Bool {
      switch self {
      case .questions: state.waiting == .question
      case .command, .change: state.waiting == .permission
      }
    }

    func decision(_ answer: ClaudeRequestAnswer.Content) -> [String: Any]? {
      switch (self, answer) {
      case (.questions(let questions), .choices(let choices)):
        questions.answered(with: choices).flatMap { try? JSONSerialization.jsonObject(with: $0) }
          .map { ["behavior": "allow", "updatedInput": $0] }
      case (.command, .decision(.allow)), (.change, .decision(.allow)): ["behavior": "allow"]
      case (.command, .decision(.deny(let words))), (.change, .decision(.deny(let words))):
        ["behavior": "deny"].merging(words.map { ["message": $0] } ?? [:]) { $1 }
      default: nil
      }
    }

    func params(input: String) -> [String: String] {
      switch self {
      case .questions: ["input": input]
      case .command(let folder): ["input": input, "tool": ClaudeCommand.toolName, "folder": folder]
      case .change(let tool, let message): ["tool": tool, "message": message]
      }
    }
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
      reply.request == id, let decision = asked.decision(reply.content)
    else { return nil }
    let output: [String: Any] = ["hookEventName": "PermissionRequest", "decision": decision]
    return try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": output])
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

  private func kageOfThisTerminal() -> String? {
    let given = environment[KageSocketChoice.socketPathVariable].flatMap { $0.isEmpty ? nil : $0 }
    let others = KageSocketChoice.isPathOnly(environment) ? [] : (try? SocketDiscovery.listAll()) ?? []
    let mine = ([given].compactMap(\.self) + others.filter { $0 != given }).filter { socket in
      let params = ["surfaceID": tab.uuidString]
      let says = ClaudeRequestSocket.ask(.owner, at: socket, params, timeoutSeconds: Self.timeForAKage)
      return says?[asked.kind.mayAnswer] == "1"
    }
    return mine.count == 1 ? mine.first : nil
  }

  private func reply(of kage: String) -> ClaudeRequestAnswer? {
    let replies = DispatchSemaphore(value: 0)
    let reply = ReplyBox()
    let params = ["surfaceID": tab.uuidString, "id": id.uuidString].merging(asked.params(input: input)) { $1 }
    Thread.detachNewThread {
      reply.fill(ClaudeRequestSocket.ask(.ask, at: kage, params, timeoutSeconds: 0)?["json"])
      replies.signal()
    }
    let end = DispatchTime.now() + longest
    while replies.wait(timeout: min(end, .now() + Self.look)) == .timedOut {
      if isOver || DispatchTime.now() >= end { return nil }
    }
    return reply.json.flatMap { try? JSONDecoder().decode(ClaudeRequestAnswer.self, from: Data($0.utf8)) }
  }
}

nonisolated enum ClaudeRequestSocket {
  static func ask(
    _ query: ClaudeRequestQuery, at socket: String, _ params: [String: String], timeoutSeconds: Int
  ) -> [String: String]? {
    guard let question = try? JSONSerialization.data(withJSONObject: params.merging(["query": query.rawValue]) { $1 }),
      let answer = try? SocketClient.sendAndReceiveData(
        to: socket, data: question, readTimeoutSeconds: timeoutSeconds),
      let json = (try? JSONSerialization.jsonObject(with: answer)) as? [String: Any], json["ok"] as? Bool == true
    else { return nil }
    return (json["data"] as? [[String: String]])?.first
  }
}

private nonisolated final class ReplyBox: @unchecked Sendable {
  private let lock = NSLock()
  private var value: String?

  var json: String? { lock.withLock { value } }

  func fill(_ json: String?) { lock.withLock { value = json } }
}
