import Foundation

/// The host's reply to `kage host repo`: the operation's journal entry, or no
/// phase when the request is too old to run and was never journaled.
nonisolated struct HostRepositoryAnswer: Codable, Equatable, Sendable {
  /// The request's operation id, echoed so the viewer knows what was answered.
  var operationID: String
  var phase: String?
  var message: String?
  var targetPath: String?

  enum CodingKeys: String, CodingKey {
    case operationID = "op"
    case phase
    case message
    case targetPath
  }
}
