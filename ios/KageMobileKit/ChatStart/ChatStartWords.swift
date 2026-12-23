import Foundation

/// What became of the tab the Mac was asked for with `kage1 claude-new`.
enum ChatStartAnswer: Equatable {
  case open
  /// The Mac opened it for an earlier request and it is closed by now.
  case closed
  case notOpened(ChatSendState.Notice)
  case unknown

  /// The statuses with which the gate says that nothing was opened.
  private static let refusals: Set<Int> = [69, 77]

  init(_ result: Result<KageSSHOutput, any Error>, on mac: String, lockedBecause: String?) {
    switch result {
    case .success(let output) where output.exitStatus == 0:
      self =
        switch try? DeviceClaudeTab.decode(output.output) {
        case nil: .unknown
        case let answer?: answer.tab == .open ? .open : .closed
        }
    case .success(let output) where Self.refusals.contains(output.exitStatus):
      guard case .failed(let reason) = ActionOutcome(result) else {
        self = .unknown
        return
      }
      self = .notOpened(Self.refused(reason, on: mac))
    case .failure(let error as TypingActionProblem) where error != .interrupted:
      self = .notOpened(.nothingSent(error.why(lockedBecause: lockedBecause)))
    case .success, .failure:
      self = .unknown
    }
  }

  private static func refused(_ reason: String, on mac: String) -> ChatSendState.Notice {
    switch reason {
    case DeviceGateRefusal.unknownAction.message:
      .nothingSent("Update Kage on \(mac) to start a conversation from this device.")
    case DeviceGateRefusal.needsTypingKey.message: .nothingSent(TypingLockFeature.viewOnly(on: mac))
    default: .nothingSent(reason)
    }
  }
}

extension ChatSendState.Notice {
  static func nothingSent(_ reason: String, offersTerminal: Bool = false) -> Self {
    Self(text: "Nothing was sent. \(reason)", offersTerminal: offersTerminal)
  }

  static let sendIt = nothingSent("Tap Send once Claude is ready.")
  static let readyNow = nothingSent("Tap Send to send it.")
  /// Said of a message that was on its way without a tap.
  static let somethingCameBetween = "Something came between. Tap Send to send it."

  static let begunAlready = nothingSent("This conversation has begun already. Tap Send to go on in it.")

  static func mayBeOpen(on mac: String) -> Self { nothingSent("The tab may be open on \(mac).") }

  static func tabClosed(on mac: String) -> Self {
    Self(text: "That tab was closed on \(mac). Nothing was sent.")
  }

  /// Said while Claude isn't ready, with the reason the chat gives for it.
  static func notReady(_ reason: String?) -> Self {
    reason.map { nothingSent($0, offersTerminal: true) } ?? .sendIt
  }
}

extension DeviceClaudeStart {
  static let noReason = "Claude isn't ready yet. The terminal shows why."

  /// Why Claude isn't ready, as far as the Mac knows.
  var reason: String? {
    switch because {
    case nil: nil
    case .shellBusy: "The shell in this tab is still busy, so Claude hasn't started there."
    case .notRunning: "Claude isn't running in this tab. The terminal shows why."
    case .asks:
      ["Claude asks something first", words.map { ": \($0)" }, ". Answer it in the terminal."]
        .compactMap(\.self).joined()
    case .noStateFile: Self.noReason
    }
  }
}
