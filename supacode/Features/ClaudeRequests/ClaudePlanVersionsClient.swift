import ComposableArchitecture
import Foundation

/// What Settings says about versions of Claude Code beside the choice for plans.
nonisolated struct ClaudePlanVersionsClient: Sendable {
  var tried: @Sendable () -> [String]
  /// Runs `claude --version`. Nil when there is none, or it doesn't say a whole version.
  var installed: @Sendable () async -> String?

  static func version(in output: String) -> String? {
    output.split(whereSeparator: \.isWhitespace).first.map(String.init)
      .flatMap { ClaudePlanApproval.isWholeVersion($0) ? $0 : nil }
  }
}

nonisolated extension ClaudePlanVersionsClient: DependencyKey {
  static let liveValue: Self = {
    let runner = ClaudeCLIRunner()
    return Self(
      tried: { ClaudePlanApprovalAccess.triedVersions() },
      installed: { (try? await runner.run(["--version"], as: .main())).flatMap(version) })
  }()

  static let testValue = Self(
    tried: unimplemented("ClaudePlanVersionsClient.tried", placeholder: []),
    installed: unimplemented("ClaudePlanVersionsClient.installed", placeholder: nil))
}

nonisolated extension DependencyValues {
  var claudePlanVersions: ClaudePlanVersionsClient {
    get { self[ClaudePlanVersionsClient.self] }
    set { self[ClaudePlanVersionsClient.self] = newValue }
  }
}
