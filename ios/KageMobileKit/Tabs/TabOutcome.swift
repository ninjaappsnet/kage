import Foundation

/// What the Mac answered to a tab request, in words for the user.
enum TabOutcome: Equatable {
  case carriedOut
  case failed(String)

  private static let longestReason = 300
  private static let errorPrefix = "Error: "

  init(_ result: Result<KageSSHOutput, any Error>) {
    switch result {
    case .success(let output) where output.exitStatus == 0:
      self = .carriedOut
    case .success(let output):
      self = .failed(Self.reason(of: output))
    case .failure(let error):
      self = .failed((error as? any LocalizedError)?.errorDescription ?? DeviceGateRefusal.failed.message)
    }
  }

  private static func reason(of output: KageSSHOutput) -> String {
    let said = (String(bytes: output.errors, encoding: .utf8) ?? "")
      .split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .last { !$0.isEmpty }
    guard var reason = said else { return DeviceGateRefusal.failed.message }
    if reason.hasPrefix(errorPrefix) { reason.removeFirst(errorPrefix.count) }
    return String(reason.prefix(longestReason))
  }
}

extension MacConnectionFeature.State {
  var shownName: String { snapshot?.machineName ?? mac.macName }
}
