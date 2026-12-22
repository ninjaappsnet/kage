import Foundation

/// Something a Mac does only over the typing connection, such as closing a tab.
public struct TypingAction: Equatable, Identifiable, Sendable {
  public var id: UUID
  var mac: PairedMac.ID
  var request: DeviceGateRequest
  /// Sent one after the other once the first was answered, whatever the answer was.
  var further: [DeviceGateRequest] = []
  /// The message a `say` request carries.
  var message: DeviceSayMessage?
  /// The answer an `answer` request carries, made at the tap.
  var answer: ClaudeRequestAnswer?
  /// The session this is for: once it is no longer on screen, nothing is sent.
  var fits: TypingLockFeature.Target?
  /// Sent without a tap, for as long as typing stays unlocked since this turn: it never asks for a Face ID, wakes a
  /// resting Mac or counts as a use.
  var turn: Int?
  /// Typing has asked for a Face ID of its own for this.
  var hasAskedForFaceID = false
}

/// Why an action wasn't carried out, or may not have been.
enum TypingActionProblem: LocalizedError, Equatable {
  case notConfirmed
  case busy
  case macUnavailable
  case interrupted
  /// The connection it waited for couldn't be made; the reason is in words for the user.
  case notReached(String)
  /// What the app knows by now speaks against it; the reason is in words for the user.
  case outdated(String)

  var errorDescription: String? {
    switch self {
    case .notConfirmed: "Nothing was done on the Mac: typing wasn't unlocked."
    case .busy: "Kage is still busy with another request. Try again in a moment."
    case .macUnavailable: "This Mac isn't connected, so nothing was done on it."
    case .interrupted: "The connection closed before the Mac answered. Check on the Mac whether it was done."
    case .notReached(let reason): "Nothing was done on the Mac. \(reason)"
    case .outdated(let reason): reason
    }
  }
}
