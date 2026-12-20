import Foundation

/// Answers what Kage's hook (`kage host claude-request`) and the gate ask over the socket.
@MainActor
enum ClaudeRequestRuntime {
  static func respond(
    _ query: ClaudeRequestQuery, params: [String: String], clientFD: Int32, requests: ClaudeRequests = .shared,
    waits: ClaudeWaits = .shared, ownsTab: (UUID) -> Bool
  ) {
    guard let tab = params["surfaceID"].flatMap(UUID.init(uuidString:)) else { return refuse(clientFD) }
    switch query {
    case .owner:
      guard requests.mayAnswer, ownsTab(tab) else { return refuse(clientFD) }
      AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [["mayAnswer": "1"]])
    case .ask:
      let input = Data((params["input"] ?? "").utf8)
      guard ownsTab(tab), let id = params["id"].flatMap(UUID.init(uuidString:)),
        requests.ask(id: id, tab: tab, input: input, from: ClaudeHookConnection(clientFD: clientFD))
      else { return refuse(clientFD) }
    case .list:
      let open = requests.list(tab: tab)
      reply(
        ClaudeRequestList(requests: open, waiting: waits.waiting(tab: tab, hasRequest: !open.isEmpty)), to: clientFD)
    case .answer:
      let json = Data((params["answer"] ?? "").utf8)
      guard let answer = try? JSONDecoder().decode(ClaudeRequestAnswer.self, from: json) else {
        return refuse(clientFD)
      }
      AgentHookSocketServer.sendQueryResponse(
        clientFD: clientFD, data: [["reply": requests.answer(answer, tab: tab).rawValue]])
    }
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
