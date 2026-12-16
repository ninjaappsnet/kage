import Foundation

extension MacSnapshot {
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

extension MacSnapshot.News: Decodable {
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

private struct Lenient<Value: Decodable>: Decodable {
  var value: Value?

  init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

extension MacSnapshot.Notification: Decodable {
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

private struct ReportedPullRequest: Decodable {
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
