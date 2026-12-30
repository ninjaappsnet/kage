import Foundation

/// What one Mac's Kage reports about itself to another Mac's Kage: the
/// `host-snapshot` socket query / `kage host snapshot` CLI output, read over
/// SSH by the Remote Kage hosts feature.
///
/// Wire contract, versioned by `schemaVersion`. Add fields as optionals so an
/// older viewer still decodes a newer host; bump the version only for a change
/// an older viewer would misread.
nonisolated struct HostSnapshot: Codable, Equatable, Sendable {
  static let currentSchemaVersion = 1

  var schemaVersion: Int
  /// `CFBundleShortVersionString` of the reporting Kage.
  var kageVersion: String
  /// The reporting Mac's own name (`Host.current().localizedName`), for display only.
  var machineName: String
  /// Absolute path of the reporting Kage's bundled zmx, nil when its sessions
  /// do not run under zmx (then nothing can attach).
  var zmxPath: String?
  /// Absolute path of the reporting Kage's bundled CLI (`Contents/Resources/bin/supacode`).
  var cliPath: String?
  /// The host's sidebar workspaces, in its switcher order.
  var workspaces: [Workspace]
  /// The host's local repositories in its sidebar order. Repositories the host
  /// itself reaches over SSH are omitted.
  var repositories: [Repository]
  /// The host's Claude Code accounts, main first. Nil from a host that predates
  /// them, which also can't open or restart tabs under an account.
  var claudeAccounts: [ClaudeAccountInfo]?
  /// Add, clone and home requests viewers sent, nil from a host that predates them.
  var repositoryOperations: [RepositoryOperation]?
  /// The host's home folder, nil from a host that predates it.
  var homePath: String?
  /// `kage1 requests` knows its word for commands. Nil from a host that predates it.
  var listsClaudesCommands: Bool?
  /// The same for its word for file changes.
  var listsClaudesChanges: Bool?
  /// The same for its word for reasons.
  var tellsClaudesReasons: Bool?
  /// The same for its word for plans.
  var listsClaudesPlans: Bool?
  /// The same for its word for approving plans.
  var listsPlanApprovals: Bool?

  /// One of the host's Claude accounts (`ClaudeAccount` on the host).
  nonisolated struct ClaudeAccountInfo: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    /// The host's menu label, usage included ("Work — 42% weekly · resets in 2d 5h").
    var menuTitle: String
    /// New tabs on the host use it when nothing more specific applies.
    var isDefault: Bool
  }

  /// An add, clone or home request a viewer sent this host (`HostRepositoryJournal`).
  nonisolated struct RepositoryOperation: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var kind: String
    var targetPath: String
    /// "running", "registering", "done" or "failed".
    var phase: String
    /// Why it failed, for "failed".
    var message: String?
    /// The clone's last progress line, while it runs.
    var progress: String?
  }

  nonisolated struct Workspace: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
  }

  nonisolated struct Repository: Codable, Equatable, Sendable, Identifiable {
    /// The host's repository id (raw, not percent-encoded).
    var id: String
    /// Sidebar display name (custom title or folder name).
    var name: String
    var rootPath: String
    /// Owning workspace id, nil when ungrouped.
    var workspaceID: String?
    var isGitRepository: Bool
    /// The host's header tint, if any.
    var color: RepositoryColorValue?
    /// Non-archived worktrees, main first, then the host's sidebar order.
    var worktrees: [Worktree]
  }

  nonisolated struct Worktree: Codable, Equatable, Sendable, Identifiable {
    /// The host's worktree id (raw, not percent-encoded). Pass to the host CLI
    /// percent-encoded, as its `-w` option expects.
    var id: String
    var name: String
    var path: String
    var isMain: Bool
    var isPinned: Bool
    /// Terminal tabs only (file viewer tabs are omitted), in strip order.
    var tabs: [Tab]
    /// The git branch the worktree is on; `name` may be a custom title. Nil from
    /// an older host, whose viewer then nests by `name`.
    var branch: String?
    /// The host's outstanding unread notification count for the worktree
    /// (its unseen counters, which survive the host trimming old entries).
    /// Nil from an older host: never read that as "no notifications".
    var unreadNotificationCount: Int?
    /// The worktree's unread notifications, newest first, at most
    /// `HostSnapshot.Notification.perWorktreeLimit`, bodies cut to
    /// `bodyLimit`. Nil from an older host.
    var notifications: [Notification]?
    /// The pull request the host shows for the worktree, nil when none (or
    /// from an older host; `unreadNotificationCount` tells the two apart).
    var pullRequest: PullRequest?
    /// The Claude account a new tab here starts as unless another is picked, whatever the tab in front runs as.
    /// Nil from an older host, which can't start Claude for a paired device.
    var newTabClaudeAccountID: String?
  }

  /// One terminal notification on the host (`WorktreeTerminalNotification`).
  nonisolated struct Notification: Codable, Equatable, Sendable, Identifiable {
    static let perWorktreeLimit = 10
    static let bodyLimit = 300

    /// The host's notification UUID string; pass it back to
    /// `kage host notifications read|dismiss --id`.
    var id: String
    /// The host tab whose surface posted it, nil when that surface is no
    /// longer a tab.
    var tabID: String?
    var title: String
    var body: String
    /// Seconds since 1970 (explicit, so no encoder date strategy is involved).
    var createdAt: Double
    var isRead: Bool
  }

  /// The host's pull request for a worktree: a wire copy of the fields the
  /// viewer's status button and git pane read (`ForgePullRequest` itself is
  /// not part of the contract).
  nonisolated struct PullRequest: Codable, Equatable, Sendable {
    static let checkLimit = 30

    var number: Int
    /// "#" (GitHub) or "!" (GitLab).
    var numberSigil: String
    var title: String
    /// `PullRequestState.displayLabel`: "OPEN", "MERGED", "CLOSED" or the raw value.
    var state: String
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
    /// At most `checkLimit`; nil when the host has no check rollup.
    var checks: [Check]?
    /// Nil from a host that predates it (the inspector then shows 0, as it
    /// does locally for a forge that doesn't report it).
    var commitsCount: Int?
  }

  nonisolated struct Check: Codable, Equatable, Sendable {
    var name: String?
    var detailsUrl: String?
    var status: String?
    var conclusion: String?
    var state: String?
  }

  nonisolated struct Tab: Codable, Equatable, Sendable, Identifiable {
    /// The host's tab UUID string.
    var id: String
    /// What the host's tab strip shows (`TabTitle.resolved`).
    var title: String
    var isFocused: Bool
    /// The tab's terminal content UUID string.
    var surfaceID: String
    /// zmx session name (`supa-<surfaceID lowercased>`); nil when the tab does
    /// not run under zmx.
    var zmxSession: String?
    /// Agents the host's presence tracking sees on this surface, sorted by kind.
    var agents: [Agent]
    /// The surface's current working directory on the host (as its shell
    /// reported it), nil when unknown. Optional on the wire: older hosts omit it.
    var workingDirectory: String?
    /// The Claude account the tab's session started under (a `claudeAccounts`
    /// id), nil when unknown or from an older host.
    var claudeAccountID: String?
    /// Whether the tab's zmx session exists on the host; false for a tab the
    /// host restored but never opened. Nil without zmx or from an older host.
    var isSessionRunning: Bool?
    /// What runs under the tab's Claude session, only for a paired device's gate that asks for it. Nil also while
    /// this Mac can't tell.
    var subagents: DeviceSubagents?
  }

  nonisolated struct Agent: Codable, Equatable, Sendable {
    /// `SkillAgent` raw value, e.g. "claude".
    var kind: String
    /// `AgentPresenceFeature.Activity` raw value: awaitingInput, busy, idle, error, compacting.
    var activity: String
    /// The Claude Code process the tab runs, so a paired device's chat finds its
    /// conversation. Nil for other agents, when unknown or from an older host.
    var processID: Int32?
  }

  /// A tint as it travels on the wire: a predefined name or `#RRGGBB[AA]`.
  nonisolated struct RepositoryColorValue: Codable, Equatable, Sendable {
    var rawValue: String
  }
}

nonisolated extension HostSnapshot.Tab {
  var isAwaitingInput: Bool { agents.contains { $0.activity == "awaitingInput" } }
  var isBusy: Bool { agents.contains { $0.activity == "busy" || $0.activity == "compacting" } }
}
