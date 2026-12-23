import Foundation

/// What became of a message, as the gate or the typing connection says it.
enum SayAnswer: Equatable {
  case typedAndReturned
  case stands(DeviceSayObstacle)
  /// Nothing of it was typed.
  case notSent(ChatSendState.Notice)
  case unknown

  init(_ result: Result<KageSSHOutput, any Error>, on mac: String, lockedBecause: String?) {
    switch result {
    case .success(let output) where output.exitStatus == 0:
      guard case .answered(_, let outcome) = try? DeviceSayWire.frame(output.output) else {
        self = .unknown
        return
      }
      self = SayAnswer(outcome)
    case .success, .failure:
      switch ActionOutcome(result, lockedBecause: lockedBecause) {
      case .carriedOut, .unknown: self = .unknown
      case .failed(let reason): self = .notSent(Self.notice(result, reason, on: mac, lockedBecause: lockedBecause))
      }
    }
  }

  private init(_ outcome: DeviceSayOutcome) {
    self =
      switch outcome {
      case .typedAndReturned: .typedAndReturned
      case .notTyped(let obstacle): .notSent(obstacle.notice)
      case .keysOnly(let obstacle): .notSent(obstacle.noticeAfterTheKeys)
      case .standsInPrompt(let obstacle): .stands(obstacle)
      }
  }

  private static func notice(
    _ result: Result<KageSSHOutput, any Error>, _ reason: String, on mac: String, lockedBecause: String?
  ) -> ChatSendState.Notice {
    switch reason {
    case DeviceGateRefusal.unknownAction.message:
      return ChatSendState.Notice(text: "Update Kage on \(mac) to send messages from this device.")
    case DeviceGateRefusal.needsTypingKey.message:
      return ChatSendState.Notice(text: "Not sent. " + TypingLockFeature.viewOnly(on: mac))
    case DeviceGateRefusal.unknownTarget.message: return DeviceSayObstacle.notRunning.notice
    default: break
    }
    guard case .failure(let error as TypingActionProblem) = result else {
      return ChatSendState.Notice(text: "Not sent. \(reason)")
    }
    return ChatSendState.Notice(text: "Not sent. \(error.why(lockedBecause: lockedBecause))")
  }
}

extension TypingActionProblem {
  /// Why nothing was sent.
  func why(lockedBecause: String?) -> String {
    switch self {
    case .notConfirmed: ["Typing wasn't unlocked.", lockedBecause].compactMap(\.self).joined(separator: " ")
    case .macUnavailable: "This Mac isn't connected."
    case .notReached(let reason): reason
    case .busy, .interrupted, .outdated: errorDescription ?? ""
    }
  }
}

extension DeviceSayObstacle {
  /// Why a message wasn't sent.
  var notice: ChatSendState.Notice {
    switch self {
    case .waiting:
      notice("Not sent: Claude is waiting for an answer. Give it in the terminal first.", isOfAClaudeNotReady: true)
    case .notRunning: notice("Not sent: Claude isn't running in this tab's terminal.", isOfAClaudeNotReady: true)
    case .notReady: notice("Not sent: Claude isn't ready yet. The terminal shows why.", isOfAClaudeNotReady: true)
    case .otherConversation: notice("Not sent: Claude is in another conversation now. Send it again to say it there.")
    case .toolsKeepComing:
      notice("Not sent: Claude started one tool after another. Try again in a moment.", offersTerminal: true)
    case .outOfTime: notice("Not sent: Claude took too long to take the text. Try again.", offersTerminal: true)
    case .anotherMessage: notice("Not sent: another message is still being typed there. Try again in a moment.")
    case .promptUnreadable:
      notice("Not sent: Kage can't read Claude's prompt on the Mac. The terminal shows it.", offersTerminal: true)
    case .twoDrafts:
      notice(
        "Not sent: two drafts are in Claude's prompt on the Mac, one of them set aside. Send or clear one there first.",
        offersTerminal: true)
    case .promptDiffers:
      notice("Not sent: Claude's prompt on the Mac changed while Kage cleared it.", offersTerminal: true)
    case .markUnknown:
      notice(
        "Not sent: Kage can't read or save on the Mac what it typed there last. Its disk may be full.",
        offersTerminal: true)
    case .whiteSpace:
      notice(
        "Not sent: Claude's prompt on the Mac holds empty lines or spaces. Clear it there first.", offersTerminal: true)
    case .empty: notice("There is nothing to send.")
    case .command: notice("Messages that begin with / are commands. Type them in the terminal.", offersTerminal: true)
    case .tooLong:
      notice("Too long to send: at most 100 lines and 15,000 characters, fewer with accents or emoji.")
    }
  }

  /// Why a message wasn't sent though the keys before it were pressed.
  fileprivate var noticeAfterTheKeys: ChatSendState.Notice {
    self.notice(
      "\(notice.text) A single “.”, “,”, “;” or “:” may stand in the prompt there, and a draft may be set aside.",
      offersTerminal: true)
  }

  private func notice(
    _ text: String, offersTerminal: Bool = false, isOfAClaudeNotReady: Bool = false
  ) -> ChatSendState.Notice {
    ChatSendState.Notice(
      text: text, offersTerminal: offersTerminal || isOfAClaudeNotReady, isOfAClaudeNotReady: isOfAClaudeNotReady)
  }

  fileprivate var stopped: String {
    switch self {
    case .waiting: "Claude asked something while it was typed."
    case .notRunning, .notReady: "Claude isn't running there any more."
    case .otherConversation: "Claude changed the conversation while it was typed."
    case .toolsKeepComing: "Claude started one tool after another."
    case .promptUnreadable: "Kage couldn't read the prompt any more."
    case .twoDrafts, .promptDiffers, .whiteSpace: "The prompt didn't show it alone."
    case .markUnknown: "Kage couldn't save on the Mac what it typed there last."
    case .outOfTime, .anotherMessage, .empty, .command, .tooLong: "Claude took too long to take it."
    }
  }
}

extension SentMessage {
  /// What is said under the message, and nothing while it is on its way.
  var doubt: String? {
    switch phase {
    case .sending, .returned: nil
    case .unknown(.cutOff): "May have arrived. The connection closed before the Mac answered."
    case .unknown(.notShown): "May have arrived. The Mac typed it, but the conversation doesn't show it."
    case .unknown(.movedOn): "May have arrived. Claude changed the conversation before it showed there."
    case .stands(let obstacle):
      "Not sent. This text, or its beginning, stands in Claude's prompt on the Mac. \(obstacle.stopped)"
    }
  }
}
