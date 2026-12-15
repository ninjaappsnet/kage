import Foundation

/// Something a Mac does only over the typing connection, such as closing a tab.
public struct TypingAction: Equatable, Identifiable, Sendable {
  public var id: UUID
  var mac: PairedMac.ID
  var request: DeviceGateRequest
  /// Sent one after the other once the first was answered, whatever the answer was.
  var further: [DeviceGateRequest] = []
}

/// Why an action wasn't carried out, or may not have been.
enum TypingActionProblem: LocalizedError, Equatable {
  case notConfirmed
  case busy
  case macUnavailable
  case interrupted
  /// What the app knows by now speaks against it; the reason is in words for the user.
  case outdated(String)

  var errorDescription: String? {
    switch self {
    case .notConfirmed: "Nothing was done on the Mac: typing wasn't unlocked."
    case .busy: "Kage is still busy with another request. Try again in a moment."
    case .macUnavailable: "This Mac isn't connected, so nothing was done on it."
    case .interrupted: "The connection closed before the Mac answered. Check on the Mac whether it was done."
    case .outdated(let reason): reason
    }
  }
}
