import Foundation

@testable import supacode

// How the app of TestFlight build 4 reads a snapshot, as in commit cc44318f (MacSnapshot.swift, MacSnapshot+Tabs.swift
// and MacSnapshot+News.swift of KageMobileKit). Never change it: that app is on people's phones.

public nonisolated struct MacSnapshot: Decodable, Equatable, Sendable {
  public struct Project: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var worktrees: [Worktree]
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
  /// `kage1 requests` knows its word for commands. Nil from a Kage from before.
  var listsClaudesCommands: Bool?
  /// The same for its word for file changes.
  var listsClaudesChanges: Bool?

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

nonisolated extension MacSnapshot.Worktree: Decodable {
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

nonisolated extension MacSnapshot.Tab: Decodable {
  private enum CodingKeys: String, CodingKey {
    case id
    case title
    case session = "zmxSession"
    case isSessionRunning
    case agents
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      id: try values.decode(String.self, forKey: .id), title: try values.decode(String.self, forKey: .title),
      session: try values.decodeIfPresent(String.self, forKey: .session),
      isSessionRunning: try values.decodeIfPresent(Bool.self, forKey: .isSessionRunning),
      agents: try values.decodeIfPresent([MacSnapshot.Agent].self, forKey: .agents) ?? [])
  }

  var isAwaitingInput: Bool { agents.contains { $0.activity == .awaitingInput } }

  var runningSession: String? { isSessionRunning == false ? nil : session }
}

nonisolated extension MacSnapshot.Activity: Decodable {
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

nonisolated extension MacSnapshot {
  /// One of the Mac's Claude Code accounts, as the Mac's snapshot lists them.
  public struct ClaudeAccount: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var isDefault: Bool

    public init(id: String, name: String, isDefault: Bool = false) {
      self.id = id
      self.name = name
      self.isDefault = isDefault
    }

    private enum CodingKeys: CodingKey {
      case id
      case name
      case isDefault
    }

    public init(from decoder: any Decoder) throws {
      let values = try decoder.container(keyedBy: CodingKeys.self)
      let id = (try? values.decode(String.self, forKey: .id)) ?? ""
      self.init(
        id: id, name: (try? values.decode(String.self, forKey: .name)) ?? id,
        isDefault: (try? values.decode(Bool.self, forKey: .isDefault)) ?? false)
    }
  }

  struct TabLocation: Equatable {
    var worktree: Worktree
    var tab: Tab
  }

  func location(ofTab id: Tab.ID) -> TabLocation? {
    for worktree in repositories.lazy.flatMap(\.worktrees) {
      if let tab = worktree.tabs.first(where: { $0.id == id }) { return TabLocation(worktree: worktree, tab: tab) }
    }
    return nil
  }

  func worktree(_ id: Worktree.ID) -> Worktree? {
    repositories.lazy.flatMap(\.worktrees).first { $0.id == id }
  }
}

nonisolated extension MacSnapshot {
  /// What a Mac reports of a worktree besides its tabs. An older Mac reports no unread count.
  public struct News: Equatable, Sendable {
    var unreadCount: Int?
    var notifications: [Notification] = []
    var pullRequest: ForgePullRequest?

    var isReported: Bool { unreadCount != nil }

    /// Newest first.
    var unread: [Notification] {
      notifications.filter { !$0.isRead }.sorted { $0.createdAt > $1.createdAt }
    }

    /// How many more are unread than the Mac lists.
    var unlisted: Int { max(0, (unreadCount ?? 0) - unread.count) }
  }

  public struct Notification: Equatable, Identifiable, Sendable {
    public var id: UUID
    var tab: Tab.ID?
    var title: String
    var body: String
    var createdAt: Date
    var isRead = false
  }

  var reportsNews: Bool { repositories.allSatisfy { $0.worktrees.allSatisfy(\.news.isReported) } }
}

nonisolated extension MacSnapshot.News: Decodable {
  private enum CodingKeys: String, CodingKey {
    case unreadCount = "unreadNotificationCount"
    case notifications
    case pullRequest
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    unreadCount = try values.decodeIfPresent(Int.self, forKey: .unreadCount)
    notifications =
      (try? values.decodeIfPresent([Lenient<MacSnapshot.Notification>].self, forKey: .notifications))?
      .compactMap(\.value) ?? []
    pullRequest = (try? values.decodeIfPresent(ReportedPullRequest.self, forKey: .pullRequest))?.pullRequest
  }
}

private nonisolated struct Lenient<Value: Decodable>: Decodable {
  var value: Value?

  init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

nonisolated extension MacSnapshot.Notification: Decodable {
  private enum CodingKeys: String, CodingKey {
    case id
    case tab = "tabID"
    case title
    case body
    case createdAt
    case isRead
  }

  public init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      id: try values.decode(UUID.self, forKey: .id), tab: try values.decodeIfPresent(String.self, forKey: .tab),
      title: try values.decode(String.self, forKey: .title), body: try values.decode(String.self, forKey: .body),
      createdAt: Date(timeIntervalSince1970: try values.decode(Double.self, forKey: .createdAt)),
      isRead: try values.decode(Bool.self, forKey: .isRead))
  }
}

private nonisolated struct ReportedPullRequest: Decodable {
  var number: Int
  var numberSigil: String
  var title: String
  var state: PullRequestState
  var isDraft: Bool
  var url: String
  var reviewDecision: String?
  var mergeable: String?
  var mergeStateStatus: String?
  var additions: Int?
  var deletions: Int?
  var headRefName: String?
  var baseRefName: String?
  var authorLogin: String?
  var checks: [ForgePullRequestStatusCheck]?
  var commitsCount: Int?

  var pullRequest: ForgePullRequest {
    ForgePullRequest(
      number: number, title: title, state: state, additions: additions, deletions: deletions, isDraft: isDraft,
      reviewDecision: reviewDecision, mergeable: mergeable, mergeStateStatus: mergeStateStatus, updatedAt: nil,
      mergedAt: nil, url: url, headRefName: headRefName, baseRefName: baseRefName, commitsCount: commitsCount,
      authorLogin: authorLogin, statusCheckRollup: checks.map { ForgePullRequestStatusCheckRollup(checks: $0) },
      mergeQueueEntry: nil, numberSigil: numberSigil)
  }
}
