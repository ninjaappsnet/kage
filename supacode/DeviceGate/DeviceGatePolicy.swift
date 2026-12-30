import Foundation

nonisolated struct DeviceGateSnapshot: Decodable, Equatable, Sendable {
  var repositories: [Repository]
  var claudeAccounts: [Account]?

  nonisolated struct Account: Decodable, Equatable, Sendable {
    var id: String
  }

  nonisolated struct Repository: Decodable, Equatable, Sendable {
    var rootPath: String
    var worktrees: [Worktree]
  }

  nonisolated struct Worktree: Decodable, Equatable, Sendable {
    var id: String
    var path: String
    var tabs: [Tab]
    var notifications: [Identified]?
    var pullRequest: PullRequest?
    /// Nil from a Kage that can't start Claude for a device.
    var newTabClaudeAccountID: String?
  }

  nonisolated struct Tab: Decodable, Equatable, Sendable {
    var id: String
    var zmxSession: String?
    var agents: [Agent]?
  }

  nonisolated struct Agent: Decodable, Equatable, Sendable {
    var kind: String
    var processID: Int32?
  }

  nonisolated struct Claude: Equatable, Sendable {
    var processID: Int32?
  }

  nonisolated struct Identified: Decodable, Equatable, Sendable {
    var id: String
  }

  nonisolated struct PullRequest: Decodable, Equatable, Sendable {
    var number: Int
  }

  static func decode(_ json: String) throws -> DeviceGateSnapshot {
    try JSONDecoder().decode(DeviceGateSnapshot.self, from: Data(json.utf8))
  }

  var projectRoots: [String] {
    repositories.flatMap { [$0.rootPath] + $0.worktrees.map(\.path) }
  }

  func worktree(_ id: String) -> Worktree? {
    repositories.lazy.flatMap(\.worktrees).first { $0.id == id }
  }

  func claude(in session: String) -> Claude? {
    let tab = repositories.lazy.flatMap(\.worktrees).flatMap(\.tabs).first { $0.zmxSession == session }
    guard let claudes = tab?.agents?.filter({ $0.kind == "claude" }), !claudes.isEmpty else { return nil }
    return Claude(processID: claudes.compactMap(\.processID).first { $0 > 1 })
  }

  var claudeProcesses: [Int32] {
    repositories.flatMap(\.worktrees).flatMap(\.tabs).flatMap { $0.agents ?? [] }
      .filter { $0.kind == "claude" }.compactMap(\.processID)
  }

  func hasSession(_ name: String) -> Bool {
    repositories.contains { $0.worktrees.contains { $0.tabs.contains { $0.zmxSession == name } } }
  }
}

nonisolated enum DeviceGatePlan: Equatable, Sendable {
  case printSnapshot
  case watch(session: String)
  case chat(session: String, processID: Int32?, lastRow: DeviceChatLastRow? = nil, reportsStart: Bool = false)
  case serveNamedFiles(session: String, processID: Int32?)
  case serveFiles
  case attach(session: String)
  case type(session: String)
  case fit(session: String, DeviceTerminalSize)
  case say(session: String, processID: Int32?)
  case claudeRequests(
    session: String, processID: Int32?, listsCommands: Bool = false, listsChanges: Bool = false,
    tellsReasons: Bool = false, listsPlans: Bool = false, listsApprovals: Bool = false)
  case answerClaude(session: String)
  case saveImage(DeviceImageFormat)
  case runKage([String])
  case startClaude(worktreeID: String, tabID: UUID, accountID: String)

  var session: String? {
    switch self {
    case .watch(let session), .attach(let session), .type(let session), .fit(let session, _), .say(let session, _),
      .claudeRequests(let session, _, _, _, _, _, _), .answerClaude(let session):
      session
    case .chat, .serveNamedFiles, .printSnapshot, .serveFiles, .saveImage, .runKage, .startClaude: nil
    }
  }
}

nonisolated enum DeviceGatePolicy {
  static func plan(
    for request: DeviceGateRequest, access: DeviceAccess, snapshot: DeviceGateSnapshot
  ) -> Result<DeviceGatePlan, DeviceGateRefusal> {
    guard access.covers(request.action.neededAccess) else { return .failure(.needsTypingKey) }
    if case .pullRequest(let worktreeID, let number, _) = request,
      let reported = snapshot.worktree(worktreeID)?.pullRequest, reported.number != number
    {
      return .failure(.otherPullRequest)
    }
    let refusal: DeviceGateRefusal = request.action == .startClaude ? .unknownFolder : .unknownTarget
    return plan(for: request, snapshot).map { .success($0) } ?? .failure(refusal)
  }

  private static func plan(for request: DeviceGateRequest, _ snapshot: DeviceGateSnapshot) -> DeviceGatePlan? {
    switch request {
    case .snapshot: .printSnapshot
    case .files: .serveFiles
    case .image(let format): .saveImage(format)
    case .watch, .attach, .type, .fit, .say, .requests, .answer: sessionPlan(request, snapshot)
    case .chat(let session, let lastRow, reportsStart: false):
      snapshot.claude(in: session).map { .chat(session: session, processID: $0.processID, lastRow: lastRow) }
    case .chat(let session, let lastRow, reportsStart: true):
      snapshot.hasSession(session)
        ? .chat(
          session: session, processID: snapshot.claude(in: session)?.processID, lastRow: lastRow, reportsStart: true)
        : nil
    case .named(let session):
      snapshot.claude(in: session).map { .serveNamedFiles(session: session, processID: $0.processID) }
    case .startTab(let worktreeID, let tabID): tab("start", worktreeID, tabID, snapshot)
    case .closeTab(let worktreeID, let tabID): tab("close", worktreeID, tabID, snapshot)
    case .newTab(let worktreeID, let tabID, let kind): newTab(worktreeID, tabID, kind, snapshot)
    case .readNotifications(let worktreeID, let id): readNotifications(worktreeID, id, snapshot)
    case .pullRequest(let worktreeID, let number, let action): pullRequest(worktreeID, number, action, snapshot)
    case .startClaude(let worktreeID, let tabID, let accountID): startClaude(worktreeID, tabID, accountID, snapshot)
    case .push, .forgetThisDevice: nil
    }
  }

  private static func startClaude(
    _ worktreeID: String, _ tabID: UUID, _ accountID: String, _ snapshot: DeviceGateSnapshot
  ) -> DeviceGatePlan? {
    guard snapshot.worktree(worktreeID)?.newTabClaudeAccountID != nil,
      snapshot.claudeAccounts?.contains(where: { $0.id == accountID }) == true
    else { return nil }
    return .startClaude(worktreeID: worktreeID, tabID: tabID, accountID: accountID)
  }

  private static func sessionPlan(_ request: DeviceGateRequest, _ snapshot: DeviceGateSnapshot) -> DeviceGatePlan? {
    let plan: DeviceGatePlan? =
      switch request {
      case .watch(let session): .watch(session: session)
      case .attach(let session): .attach(session: session)
      case .type(let session): .type(session: session)
      case .fit(let session, let rows, let columns):
        .fit(session: session, DeviceTerminalSize(rows: rows, columns: columns))
      case .say(let session): .say(session: session, processID: snapshot.claude(in: session)?.processID)
      case .requests(
        let session, let listsCommands, let listsChanges, let tellsReasons, let listsPlans,
        let listsApprovals):
        .claudeRequests(
          session: session, processID: snapshot.claude(in: session)?.processID, listsCommands: listsCommands,
          listsChanges: listsChanges, tellsReasons: tellsReasons, listsPlans: listsPlans,
          listsApprovals: listsApprovals)
      case .answer(let session): .answerClaude(session: session)
      default: nil
      }
    return plan?.session.map(snapshot.hasSession) == true ? plan : nil
  }

  static func encoded(_ worktreeID: String) -> String {
    worktreeID.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
  }

  private static let unreserved = CharacterSet(
    charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")

  private static func tab(
    _ verb: String, _ worktreeID: String, _ tabID: UUID, _ snapshot: DeviceGateSnapshot
  ) -> DeviceGatePlan? {
    guard let tab = snapshot.worktree(worktreeID)?.tabs.first(where: { UUID(uuidString: $0.id) == tabID })
    else { return nil }
    return .runKage(["host", "tab", verb, "-w", encoded(worktreeID), "--tab", tab.id])
  }

  private static func newTab(
    _ worktreeID: String, _ tabID: UUID, _ kind: DeviceNewTab, _ snapshot: DeviceGateSnapshot
  ) -> DeviceGatePlan? {
    guard snapshot.worktree(worktreeID) != nil else { return nil }
    let place = ["-w", encoded(worktreeID), "--id", tabID.uuidString]
    switch kind {
    case .shell: return .runKage(["tab", "new"] + place + ["--background"])
    case .claude: return .runKage(["tab", "new"] + place + ["--background", "--input=claude"])
    case .claudeAccount(let id):
      guard snapshot.claudeAccounts?.contains(where: { $0.id == id }) == true else { return nil }
      return .runKage(["host", "claude-tab", "new"] + place + ["--account=\(id)", "--input=claude"])
    }
  }

  private static func readNotifications(
    _ worktreeID: String, _ id: UUID?, _ snapshot: DeviceGateSnapshot
  ) -> DeviceGatePlan? {
    guard let worktree = snapshot.worktree(worktreeID) else { return nil }
    let arguments = ["host", "notifications", "read", "-w", encoded(worktreeID)]
    guard let id else { return .runKage(arguments) }
    guard let known = worktree.notifications?.first(where: { UUID(uuidString: $0.id) == id }) else { return nil }
    return .runKage(arguments + ["--id", known.id])
  }

  private static func pullRequest(
    _ worktreeID: String, _ number: Int, _ action: DevicePullRequestAction, _ snapshot: DeviceGateSnapshot
  ) -> DeviceGatePlan? {
    guard snapshot.worktree(worktreeID)?.pullRequest != nil else { return nil }
    return .runKage(["host", "pr", action.rawValue, "-w", encoded(worktreeID), "--number", String(number)])
  }
}
