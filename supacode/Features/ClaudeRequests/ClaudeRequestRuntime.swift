import Foundation
import SupacodeSettingsShared

@MainActor
enum ClaudeRequestRuntime {
  private static let logger = SupaLogger("ClaudeRequests")

  static func respond(
    _ query: ClaudeRequestQuery, params: [String: String], clientFD: Int32, requests: ClaudeRequests = .shared,
    waits: ClaudeWaits = .shared, ownsTab: (UUID) -> Bool
  ) {
    guard let tab = params["surfaceID"].flatMap(UUID.init(uuidString:)) else { return refuse(clientFD) }
    switch query {
    case .owner:
      let kinds = ClaudeRequestKind.allCases.filter(requests.mayAnswer)
      guard !kinds.isEmpty, ownsTab(tab) else { return refuse(clientFD) }
      let says = Dictionary(uniqueKeysWithValues: kinds.map { ($0.mayAnswer, "1") })
      AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [says])
    case .ask:
      guard ownsTab(tab), let id = params["id"].flatMap(UUID.init(uuidString:)),
        ask(id: id, tab: tab, params, from: ClaudeHookConnection(clientFD: clientFD), requests)
      else { return refuse(clientFD) }
    case .list:
      reply(list(tab, withCommands: params[ClaudeRequestQuery.withCommands] == "1", requests, waits), to: clientFD)
    case .answer:
      let json = Data((params["answer"] ?? "").utf8)
      guard let answer = try? JSONDecoder().decode(ClaudeRequestAnswer.self, from: json) else {
        return refuse(clientFD)
      }
      AgentHookSocketServer.sendQueryResponse(
        clientFD: clientFD, data: [["reply": requests.answer(answer, tab: tab).rawValue]])
    }
  }

  private static func ask(
    id: UUID, tab: UUID, _ params: [String: String], from hook: ClaudeHookConnection, _ requests: ClaudeRequests
  ) -> Bool {
    let input = Data((params["input"] ?? "").utf8)
    switch params["tool"] {
    case nil: return requests.ask(id: id, tab: tab, input: input, from: hook)
    case ClaudeCommand.toolName where requests.mayAnswer(.command):
      switch ClaudeCommand.read(input, folder: params["folder"] ?? "") {
      case .success(let command): return requests.ask(id: id, tab: tab, command: command, from: hook)
      case .failure(let problem):
        logger.warning("A command stays in the terminal: \(problem.words)")
        return false
      }
    default: return false
    }
  }

  private static func list(
    _ tab: UUID, withCommands: Bool, _ requests: ClaudeRequests, _ waits: ClaudeWaits
  ) -> ClaudeRequestList {
    let open = requests.list(tab: tab, withCommands: withCommands)
    let commands: ClaudeWaits.ListedCommands =
      if open.contains(where: { $0.command != nil }) { .listed } else {
        withCommands && requests.mayAnswer(.command) ? .missing : .notAsked
      }
    return ClaudeRequestList(
      requests: open, waiting: waits.waiting(tab: tab, hasRequest: !open.isEmpty, commands: commands))
  }

  static func reply(_ value: some Encodable, to clientFD: Int32) {
    guard let json = (try? JSONEncoder().encode(value)).flatMap({ String(data: $0, encoding: .utf8) }) else {
      return refuse(clientFD)
    }
    AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [["json": json]])
  }

  private static func refuse(_ clientFD: Int32) {
    AgentHookSocketServer.sendCommandResponse(clientFD: clientFD, ok: false, error: "Refused.")
  }
}
