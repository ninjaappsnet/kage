import Foundation

extension MacSnapshot {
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
