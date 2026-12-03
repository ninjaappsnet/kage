import Foundation

/// The `supacode host repo` command line for a request, and its answer.
nonisolated enum RemoteKageRepositoryCommand {
  static func arguments(for request: HostRepositoryRequest) -> [String] {
    var arguments = [
      "host", "repo", request.kind.rawValue,
      "--op", request.operationID.uuidString,
      "--created-at", String(Int(request.createdAt.timeIntervalSince1970)),
    ]
    switch request.kind {
    case .add:
      arguments += ["--", request.path ?? ""]
    case .clone:
      arguments += ["--parent=\(request.parent ?? "")"]
      if let name = request.name { arguments.append("--name=\(name)") }
      if let branch = request.branch { arguments.append("--branch=\(branch)") }
      arguments += ["--", request.url ?? ""]
    case .home:
      break
    }
    return arguments
  }

  /// The JSON line among whatever the login shell printed around it.
  static func decodeAnswer(_ stdout: String) -> Result<HostRepositoryAnswer, RemoteKageError> {
    for line in stdout.split(whereSeparator: \.isNewline).reversed() {
      if let answer = try? JSONDecoder().decode(HostRepositoryAnswer.self, from: Data(line.utf8)) {
        return .success(answer)
      }
    }
    return .failure(.unreachable("The host's Kage gave no answer."))
  }

  /// Failures that never reached the host's Kage and won't change on a retry.
  static let finalFailures: Set<String> = [
    RemoteKageCommandResult.notInstalledMessage, RemoteKageTransport.unsafeHostMessage,
  ]
}
