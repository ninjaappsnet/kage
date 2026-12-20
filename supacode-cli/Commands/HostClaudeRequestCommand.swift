import ArgumentParser
import Darwin
import Dispatch
import Foundation

extension HostCommand {
  /// Claude Code runs this when it asks a question (`Resources/ClaudeAnswers`). It waits for an answer from a paired
  /// device and prints it. In every other case it leaves with status 0 and without a word, which is the only end
  /// that leaves Claude Code's own prompt as it was.
  struct ClaudeRequest: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "claude-request",
      abstract: "Wait for a paired device to answer a question of Claude. Claude Code starts it.",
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

/// One question of Claude and the process that asks it.
nonisolated struct ClaudeRequestHook {
  /// Ends before Claude Code's own time limit for the hook (86,400 s in hooks.json), which would be a failure.
  static let longest: Double = 85_800
  private static let longestInput = 1 << 20
  private static let timeForTheState: Double = 1
  private static let timeForAKage = 2
  private static let look: Double = 0.5

  private nonisolated struct Event: Decodable {
    var hookEventName: String
    var toolName: String
    var agentID: String?

    private enum CodingKeys: String, CodingKey {
      case hookEventName = "hook_event_name"
      case toolName = "tool_name"
      case agentID = "agent_id"
    }
  }

  private let id = UUID()
  private let questions: ClaudeQuestions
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
      event.hookEventName == "PermissionRequest", event.toolName == ClaudeQuestions.toolName, event.agentID == nil,
      environment["CLAUDE_CODE_SESSION_ATTENDED"] == "1", environment["CLAUDE_CODE_ENTRYPOINT"] == "cli",
      let tab = environment["SUPACODE_SURFACE_ID"].flatMap(UUID.init(uuidString:)),
      let claude = environment["CLAUDE_PID"].flatMap(pid_t.init), claude > 0,
      let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any], let tool = json["tool_input"],
      JSONSerialization.isValidJSONObject(tool), let raw = try? JSONSerialization.data(withJSONObject: tool),
      let questions = ClaudeQuestions(input: raw), let text = String(data: raw, encoding: .utf8)
    else { return nil }
    self.questions = questions
    self.input = text
    self.tab = tab
    self.claude = claude
    self.environment = environment
    self.longest = longest
    folder =
      environment["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : $0 }
      ?? (environment["HOME"] ?? NSHomeDirectory()) + "/.claude"
  }

  /// What Claude Code is told, once a device has answered.
  func answer() -> Data? {
    guard waitsForAnAnswer(), let kage = kageOfThisTerminal(), let reply = reply(of: kage),
      reply.request == id, let input = questions.answered(with: reply.choices),
      let updated = try? JSONSerialization.jsonObject(with: input)
    else { return nil }
    let decision: [String: Any] = ["behavior": "allow", "updatedInput": updated]
    let output: [String: Any] = ["hookEventName": "PermissionRequest", "decision": decision]
    return try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": output])
  }

  private func waitsForAnAnswer() -> Bool {
    let end = Date(timeIntervalSinceNow: Self.timeForTheState)
    repeat {
      if ClaudeState.of(claude, in: folder)?.asksAQuestion == true { return true }
      Thread.sleep(forTimeInterval: 0.05)
    } while Date() < end
    return false
  }

  /// A state that can't be read for a moment says nothing.
  private var isOver: Bool {
    if kill(claude, 0) != 0, errno == ESRCH { return true }
    return ClaudeState.of(claude, in: folder).map { !$0.isWaiting } ?? false
  }

  /// A terminal outlives the Kage it was opened in, so the running ones are asked as well. Only the one that says the
  /// terminal is its own is told the question.
  private func kageOfThisTerminal() -> String? {
    let given = environment[KageSocketChoice.socketPathVariable].flatMap { $0.isEmpty ? nil : $0 }
    let others = KageSocketChoice.isPathOnly(environment) ? [] : (try? SocketDiscovery.listAll()) ?? []
    return ([given].compactMap(\.self) + others.filter { $0 != given }).first { socket in
      let params = ["surfaceID": tab.uuidString]
      return ClaudeRequestSocket.ask(.owner, at: socket, params, timeoutSeconds: Self.timeForAKage)?["mayAnswer"] == "1"
    }
  }

  private func reply(of kage: String) -> ClaudeRequestAnswer? {
    let replies = DispatchSemaphore(value: 0)
    let reply = ReplyBox()
    Thread.detachNewThread {
      let params = ["surfaceID": tab.uuidString, "id": id.uuidString, "input": input]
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

/// Asks one Kage something about Claude's questions. Never starts a Kage.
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
