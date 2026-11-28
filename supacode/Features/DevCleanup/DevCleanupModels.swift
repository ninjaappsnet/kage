import Foundation
import SupacodeSettingsShared

/// A machine a cleanup scans: this Mac, or a remote Kage host over ssh.
nonisolated enum DevCleanupTarget: Equatable, Sendable {
  case thisMac(repositoryRoots: [String], mergedWorktrees: [String])
  case host(RemoteKageHost, repositoryRoots: [String])

  static let thisMacID = "this-mac"

  var id: String {
    switch self {
    case .thisMac: Self.thisMacID
    case .host(let host, _): host.id.uuidString
    }
  }

  var name: String {
    switch self {
    case .thisMac: "This Mac"
    case .host(let host, _): host.name
    }
  }

  var repositoryRoots: [String] {
    switch self {
    case .thisMac(let roots, _), .host(_, let roots): roots
    }
  }

  /// Worktrees Kage saw merge as pull requests; only this Mac tracks them.
  var mergedWorktrees: [String] {
    switch self {
    case .thisMac(_, let merged): merged
    case .host: []
    }
  }
}

/// What a scan can look at, gathered by `AppFeature` when a scan starts: this
/// Mac's git repositories and the online remote hosts' (from their snapshots).
nonisolated struct DevCleanupInputs: Equatable, Sendable {
  struct RemoteHostInput: Equatable, Sendable {
    var host: RemoteKageHost
    var repositoryRoots: [String]
  }

  var localRoots: [String] = []
  var hosts: [RemoteHostInput] = []

  func targets(mergedWorktrees: [String]) -> [DevCleanupTarget] {
    [.thisMac(repositoryRoots: localRoots, mergedWorktrees: mergedWorktrees)]
      + hosts.map { .host($0.host, repositoryRoots: $0.repositoryRoots) }
  }
}

/// One machine's scan: what it offers, or why it couldn't be scanned.
nonisolated struct DevCleanupMachineScan: Equatable, Sendable, Identifiable {
  var target: DevCleanupTarget
  var candidates: [DevCleanupScript.Candidate]
  var error: String?

  var id: String { target.id }
  var totalKilobytes: Int64 { candidates.reduce(0) { $0 + $1.kilobytes } }
}

/// A candidate in the review, unique across machines.
nonisolated struct DevCleanupItemID: Hashable, Sendable {
  var machine: String
  var path: String
}
