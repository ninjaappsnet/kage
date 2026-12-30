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
    plans: @escaping ClaudePlanApprovalAccess.Read = ClaudePlanApprovalAccess.live, ownsTab: (UUID) -> Bool,
    project: @escaping (UUID) -> String?
  ) {
    guard let tab = params["surfaceID"].flatMap(UUID.init(uuidString:)) else { return refuse(clientFD) }
    switch query {
    case .owner:
      guard let says = owner(tab, requests, waits, ownsTab: ownsTab) else { return refuse(clientFD) }
      AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [says])
    case .ask:
      guard ownsTab(tab), let id = params["id"].flatMap(UUID.init(uuidString:)) else { return refuse(clientFD) }
      if ClaudeChange.toolNames.contains(params["tool"] ?? "") {
        let message = Data((params["message"] ?? "").utf8)
        return keep(AskedChange(id: id, tab: tab, message: message, clientFD: clientFD), requests, changes, project)
      }
      let hook = ClaudeHookConnection(clientFD: clientFD)
      let isKept =
        params["tool"] == ClaudePlan.toolName
        ? askWithAPlan(id: id, tab: tab, params, from: hook, (requests, plans))
        : ask(id: id, tab: tab, params, from: hook, requests)
      guard isKept else { return refuse(clientFD) }
    case .list:
      reply(list(tab, params, requests, waits, ownsTab: ownsTab), to: clientFD)
    case .tooLong:
      noteTooLong(tab, params, requests, waits, ownsTab: ownsTab)
      AgentHookSocketServer.sendCommandResponse(clientFD: clientFD, ok: true)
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

  /// The file is looked at only while devices may approve plans.
  private static func askWithAPlan(
    id: UUID, tab: UUID, _ params: [String: String], from hook: ClaudeHookConnection,
    _ kage: (requests: ClaudeRequests, read: ClaudePlanApprovalAccess.Read)
  ) -> Bool {
    let plan = ClaudePlan(text: params["plan"] ?? "")
    let file = kage.requests.mayApprovePlans ? params[ClaudeRequestQuery.file] : nil
    let access = file.flatMap { kage.read(plan, $0, params[ClaudeRequestQuery.version]) }
    return kage.requests.ask(id: id, tab: tab, plan: plan, access: access, from: hook)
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
        refuse(asked.clientFD, because: problem.isTooLong ? .changeTooLong : nil)
      }
    }
  }

  static func owner(
    _ tab: UUID, _ requests: ClaudeRequests, _ waits: ClaudeWaits, ownsTab: (UUID) -> Bool
  ) -> [String: String]? {
    let kinds = ClaudeRequestKind.allCases.filter(requests.mayAnswer)
    guard !kinds.isEmpty, ownsTab(tab) else { return nil }
    var says = Dictionary(uniqueKeysWithValues: kinds.map { ($0.mayAnswer, "1") })
    if requests.mayApprovePlans { says[ClaudeRequestQuery.mayApprovePlans] = "1" }
    if kinds.contains(.change) || kinds.contains(.plan) {
      says[ClaudeRequestQuery.wait] = waits.openWait(tab: tab)?.uuidString
    }
    return says
  }

  static func noteTooLong(
    _ tab: UUID, _ params: [String: String], _ requests: ClaudeRequests, _ waits: ClaudeWaits,
    ownsTab: (UUID) -> Bool
  ) {
    guard ownsTab(tab), let tool = params["tool"],
      let wait = params[ClaudeRequestQuery.wait].flatMap(UUID.init(uuidString:))
    else { return }
    let reason: ClaudeWaiting.Reason = tool == ClaudePlan.toolName ? .planTooLong : .changeTooLong
    if requests.mayAnswer(reason.kind) { waits.note(reason, tab: tab, wait: wait, tool: tool) }
  }

  static func list(
    _ tab: UUID, _ params: [String: String], _ requests: ClaudeRequests, _ waits: ClaudeWaits,
    ownsTab: (UUID) -> Bool
  ) -> ClaudeRequestList {
    let withCommands = params[ClaudeRequestQuery.withCommands] == "1"
    let withChanges = params[ClaudeRequestQuery.withChanges] == "1"
    let withPlans = params[ClaudeRequestQuery.withPlans] == "1"
    let open = requests.list(
      tab: tab, withCommands: withCommands, withChanges: withChanges, withPlans: withPlans,
      withApprovals: params[ClaudeRequestQuery.withApprovals] == "1")
    let mayList =
      withCommands && requests.mayAnswer(.command) || withChanges && requests.mayAnswer(.change)
      || withPlans && requests.mayAnswer(.plan)
    let permissions: ClaudeWaits.ListedPermissions =
      if open.contains(where: \.isDecided) { .listed } else { mayList ? .missing : .notAsked }
    var reasons: Set<ClaudeWaiting.Reason> = []
    if params[ClaudeRequestQuery.withReasons] == "1", ownsTab(tab) {
      if requests.mayAnswer(.change) { reasons.insert(.changeTooLong) }
      if withPlans, requests.mayAnswer(.plan) { reasons.insert(.planTooLong) }
    }
    return ClaudeRequestList(
      requests: open,
      waiting: waits.waiting(
        tab: tab, hasRequest: !open.isEmpty, permissions: permissions, telling: reasons))
  }

  static func reply(_ value: some Encodable, to clientFD: Int32) {
    guard let json = (try? JSONEncoder().encode(value)).flatMap({ String(data: $0, encoding: .utf8) }) else {
      return refuse(clientFD)
    }
    AgentHookSocketServer.sendQueryResponse(clientFD: clientFD, data: [["json": json]])
  }

  private static func refuse(_ clientFD: Int32, because reason: ClaudeWaiting.Reason? = nil) {
    AgentHookSocketServer.sendCommandResponse(clientFD: clientFD, ok: false, error: reason?.rawValue ?? "Refused.")
  }
}
