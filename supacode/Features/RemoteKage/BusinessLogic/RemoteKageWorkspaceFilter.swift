import Foundation
import Sharing

/// The workspace each remote host's sidebar shows, picked from the host's
/// heading the way "This Mac" picks its own: one workspace at a time, or all
/// projects (no entry). Persisted as one JSON object in `UserDefaults`, keyed
/// by host id, and kept out of `SidebarStructure` like the rest of the remote
/// sidebar state.
nonisolated struct RemoteKageWorkspaceFilter: Equatable, RawRepresentable, Sendable {
  private var workspaceByHost: [String: String] = [:]

  init() {}

  init?(rawValue: String) {
    guard let data = rawValue.data(using: .utf8),
      let decoded = try? JSONDecoder().decode([String: String].self, from: data)
    else { return nil }
    workspaceByHost = decoded
  }

  var rawValue: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data = (try? encoder.encode(workspaceByHost)) ?? Data("{}".utf8)
    return String(bytes: data, encoding: .utf8) ?? "{}"
  }

  /// The chosen workspace's id, nil for all projects.
  func workspaceID(for hostID: RemoteKageHost.ID) -> String? {
    workspaceByHost[hostID.uuidString]
  }

  mutating func setWorkspace(_ workspaceID: String?, for hostID: RemoteKageHost.ID) {
    workspaceByHost[hostID.uuidString] = workspaceID
  }

  /// Shows the group holding a selected row: its workspace, or all projects
  /// for a row in no workspace. A row the filter already shows changes nothing.
  func revealing(host hostID: RemoteKageHost.ID, group: RemoteKageSidebarModel.Group.GroupID?) -> Self {
    guard let current = workspaceID(for: hostID), let group else { return self }
    var next = self
    switch group {
    case .workspace(let id) where id == current:
      return self
    case .workspace(let id):
      next.setWorkspace(id, for: hostID)
    case .ungrouped:
      next.setWorkspace(nil, for: hostID)
    }
    return next
  }
}

nonisolated extension SharedReaderKey where Self == AppStorageKey<RemoteKageWorkspaceFilter>.Default {
  static var remoteKageWorkspaceFilter: Self {
    Self[.appStorage("remoteKageWorkspaceFilter"), default: RemoteKageWorkspaceFilter()]
  }
}
