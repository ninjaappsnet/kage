import Foundation
import SupacodeSettingsShared

@MainActor
enum ClaudeRequestRuntime {
  private static let logger = SupaLogger("ClaudeRequests")

  private struct AskedChange {
    var id: UUID
    var tab: UUID
    var message: Data
    var clientFD: Int32
  }

  static func respond(
    _ query: ClaudeRequestQuery, params: [String: String], clientFD: Int32, requests: ClaudeRequests = .shared,
    waits: ClaudeWaits = .shared, changes: @escaping ClaudeChangeAccess.Read = ClaudeChangeAccess.live,
    ownsTab: (UUID) -> Bool, project: @escaping (UUID) -> String? = { _ in nil }
  ) {
    guard let tab = params["surfaceID"].flatMap(UUID.init(uuidString:)) else { return refuse(clientFD) }
    switch query {
    case .owner:
      let kinds = ClaudeRequestKind.allCases.filter(requests.mayAnswer)
      guard !kinds.isEmpty, ownsTab(tab) else { return refuse(clientFD) }
      let says = Dictionary(uniqueKeysWithValues: kinds.map { ($0.mayAnswer, "1") })
      AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [says])
    case .ask:
      guard ownsTab(tab), let id = params["id"].flatMap(UUID.init(uuidString:)) else { return refuse(clientFD) }
      if ClaudeChange.toolNames.contains(params["tool"] ?? "") {
        let message = Data((params["message"] ?? "").utf8)
        return keep(AskedChange(id: id, tab: tab, message: message, clientFD: clientFD), requests, changes, project)
      }
      guard ask(id: id, tab: tab, params, from: ClaudeHookConnection(clientFD: clientFD), requests) else {
        return refuse(clientFD)
      }
    case .list:
      let list = list(
        tab, withCommands: params[ClaudeRequestQuery.withCommands] == "1",
        withChanges: params[ClaudeRequestQuery.withChanges] == "1", requests, waits)
      reply(list, to: clientFD)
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

  /// The file is read beside the main actor, so what may have changed by then is asked again before the change is kept.
  private static func keep(
    _ asked: AskedChange, _ requests: ClaudeRequests, _ read: @escaping ClaudeChangeAccess.Read,
    _ project: @escaping (UUID) -> String?
  ) {
    guard requests.mayAnswer(.change), let folder = project(asked.tab) else { return refuse(asked.clientFD) }
    Task {
      switch await Task.detached(operation: { read(asked.message, folder) }).value {
      case .success(let change):
        let hook = ClaudeHookConnection(clientFD: asked.clientFD)
        guard project(asked.tab) == folder, requests.ask(id: asked.id, tab: asked.tab, change: change, from: hook)
        else { return refuse(asked.clientFD) }
      case .failure(let problem):
        logger.warning("A change stays in the terminal: \(problem.words)")
        refuse(asked.clientFD)
      }
    }
  }

  private static func list(
    _ tab: UUID, withCommands: Bool, withChanges: Bool, _ requests: ClaudeRequests, _ waits: ClaudeWaits
  ) -> ClaudeRequestList {
    let open = requests.list(tab: tab, withCommands: withCommands, withChanges: withChanges)
    let mayList = withCommands && requests.mayAnswer(.command) || withChanges && requests.mayAnswer(.change)
    let permissions: ClaudeWaits.ListedPermissions =
      if open.contains(where: \.isDecided) { .listed } else { mayList ? .missing : .notAsked }
    return ClaudeRequestList(
      requests: open, waiting: waits.waiting(tab: tab, hasRequest: !open.isEmpty, permissions: permissions))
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
