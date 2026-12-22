import ComposableArchitecture
import Foundation

/// What Forget This Mac makes of the answer to the removal it sent that Mac.
enum ForgetAnswer: Equatable {
  /// The Mac removed this device.
  case removed
  /// The Mac that proved its pinned host key no longer takes this device's keys.
  case keyRefused
  /// This device may still have access to the Mac.
  case unconfirmed

  init(_ result: Result<KageSSHOutput, any Error>, of mac: MacConnectionFeature.State) {
    if case .success(let output) = result, output.exitStatus == 0 {
      self = .removed
    } else if mac.phase == .stopped(.notAccepted) || Self.isTypingKeyRefused(result, on: mac.mac.macName) {
      self = .keyRefused
    } else {
      self = .unconfirmed
    }
  }

  /// Typing words a typing key the Mac refused this way, and only that.
  private static func isTypingKeyRefused(_ result: Result<KageSSHOutput, any Error>, on name: String) -> Bool {
    guard case .failure(let error as TypingActionProblem) = result else { return false }
    return error == .notReached(TypingLockFeature.viewOnly(on: name))
  }

  static func mayStillHaveAccess(_ name: String) -> AlertState<ProjectsFeature.Action.Alert> {
    AlertState {
      TextState("This Device May Still Have Access to \(name)")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState(
        "Kage couldn't confirm that \(name) removed this device. On \(name), open Kage's Settings → iPhone & iPad "
          + "and choose Remove… for this device.")
    }
  }
}
