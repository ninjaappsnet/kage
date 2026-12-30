import Foundation

public struct MacSnapshot: Decodable, Equatable, Sendable {
  public struct Project: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var worktrees: [Worktree]
    /// Nil when it is in no workspace.
    var workspaceID: String?
  }

  struct Workspace: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
  }

  public struct Worktree: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var branch: String?
    public var tabs: [Tab] = []
    public var path: String?
    /// The account of a Claude in a new tab there. Nil from a Kage that can't start one for a device.
    var newTabClaudeAccountID: String?
    var news = News()
  }

  public struct Tab: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var session: String?
    public var isSessionRunning: Bool?
    public var agents: [Agent] = []
    /// Nil when the Mac can't tell, or from a Kage from before.
    var subagents: DeviceSubagents?
  }

  public struct Agent: Decodable, Equatable, Sendable {
    public var kind: String
    public var activity: Activity
  }

  public enum Activity: Equatable, Sendable {
    case awaitingInput
    case busy
    case idle
    case error
    case compacting
    case unknown(String)
  }

  public var machineName: String
  public var repositories: [Project]
  public var claudeAccounts: [ClaudeAccount]?
  /// In the order of the Mac's own switcher.
  var workspaces: [Workspace]?
  /// `kage1 requests` knows its word for commands. Nil from a Kage from before.
  var listsClaudesCommands: Bool?
  /// The same for its word for file changes.
  var listsClaudesChanges: Bool?
  /// The same for its word for reasons.
  var tellsClaudesReasons: Bool?
  /// The same for its word for plans.
  var listsClaudesPlans: Bool?
  /// The same for its word for whether a plan can be approved.
  var listsPlanApprovals: Bool?

  public init(machineName: String, repositories: [Project]) {
    self.machineName = machineName
    self.repositories = repositories
  }

  public static func decode(_ output: Data) throws -> MacSnapshot {
    try JSONDecoder().decode(MacSnapshot.self, from: output)
  }

  func tab(_ id: Tab.ID) -> Tab? {
    repositories.lazy.flatMap(\.worktrees).flatMap(\.tabs).first { $0.id == id }
  }
}

extension MacSnapshot.Worktree: Decodable {
  private enum CodingKeys: CodingKey {
    case id
    case name
    case branch
    case tabs
    case path
    case newTabClaudeAccountID
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      id: try values.decode(String.self, forKey: .id), name: try values.decode(String.self, forKey: .name),
      branch: try values.decodeIfPresent(String.self, forKey: .branch),
      tabs: try values.decodeIfPresent([MacSnapshot.Tab].self, forKey: .tabs) ?? [],
      path: try values.decodeIfPresent(String.self, forKey: .path))
    newTabClaudeAccountID = try values.decodeIfPresent(String.self, forKey: .newTabClaudeAccountID)
    news = try MacSnapshot.News(from: decoder)
  }
}

extension MacSnapshot.Tab: Decodable {
  private enum CodingKeys: String, CodingKey {
    case id
    case title
    case session = "zmxSession"
    case isSessionRunning
    case agents
    case subagents
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      id: try values.decode(String.self, forKey: .id), title: try values.decode(String.self, forKey: .title),
      session: try values.decodeIfPresent(String.self, forKey: .session),
      isSessionRunning: try values.decodeIfPresent(Bool.self, forKey: .isSessionRunning),
      agents: try values.decodeIfPresent([MacSnapshot.Agent].self, forKey: .agents) ?? [],
      subagents: try values.decodeIfPresent(DeviceSubagents.self, forKey: .subagents))
  }

  var isAwaitingInput: Bool { agents.contains { $0.activity == .awaitingInput } }

  var runningSession: String? { isSessionRunning == false ? nil : session }
}

extension MacSnapshot.Activity: Decodable {
  public init(from decoder: any Decoder) throws {
    let name = try decoder.singleValueContainer().decode(String.self)
    self =
      switch name {
      case "awaitingInput": .awaitingInput
      case "busy": .busy
      case "idle": .idle
      case "error": .error
      case "compacting": .compacting
      default: .unknown(name)
      }
  }
}
