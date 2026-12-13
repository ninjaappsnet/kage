import Foundation

public struct MacSnapshot: Decodable, Equatable, Sendable {
  public struct Project: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var worktrees: [Worktree]
  }

  public struct Worktree: Decodable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var branch: String?
  }

  public var machineName: String
  public var repositories: [Project]

  public init(machineName: String, repositories: [Project]) {
    self.machineName = machineName
    self.repositories = repositories
  }

  public static func decode(_ output: Data) throws -> MacSnapshot {
    try JSONDecoder().decode(MacSnapshot.self, from: output)
  }
}
