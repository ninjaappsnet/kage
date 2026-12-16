import Foundation

/// What became of a request sent over the typing connection, in words for the user.
enum ActionOutcome: Equatable {
  case carriedOut
  case failed(String)
  /// The Mac may have done it or not.
  case unknown(String)

  private static let longestReason = 300
  private static let errorPrefix = "Error: "

  /// `lockedBecause` is why typing is locked, which is why an action that waited for it was dropped.
  init(_ result: Result<KageSSHOutput, any Error>, lockedBecause: String? = nil) {
    switch result {
    case .success(let output) where output.exitStatus == 0:
      self = .carriedOut
    case .success(let output):
      self = .failed(Self.reason(of: output))
    case .failure(let error as TypingActionProblem) where error != .interrupted:
      let reasons = [error.errorDescription, error == .notConfirmed ? lockedBecause : nil]
      self = .failed(reasons.compactMap(\.self).joined(separator: " "))
    case .failure(let error):
      self = .unknown((error as? any LocalizedError)?.errorDescription ?? DeviceGateRefusal.failed.message)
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
