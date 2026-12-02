import Foundation

/// The add sheet's fields for one host, before they become a request.
nonisolated struct RemoteKageAddRepositoryDraft: Equatable, Sendable {
  enum Mode: Equatable, Sendable {
    case add
    case clone
  }

  var hostID: RemoteKageHost.ID
  var mode: Mode
  var path = ""
  var url = ""
  var parent = ""
  var name = ""
  var branch = ""
  /// Why the host would refuse what is typed, shown under the fields.
  var problem: String?

  /// The request the fields describe, trimmed; empty optional fields are left out.
  func request(id: UUID, createdAt: Date) -> HostRepositoryRequest {
    switch mode {
    case .add:
      return HostRepositoryRequest(operationID: id, createdAt: createdAt, kind: .add, path: Self.trimmed(path))
    case .clone:
      return HostRepositoryRequest(
        operationID: id, createdAt: createdAt, kind: .clone, url: Self.trimmed(url), parent: Self.trimmed(parent),
        name: Self.trimmed(name), branch: Self.trimmed(branch))
    }
  }

  private static func trimmed(_ field: String) -> String? {
    let value = field.trimmingCharacters(in: .whitespaces)
    return value.isEmpty ? nil : value
  }
}
