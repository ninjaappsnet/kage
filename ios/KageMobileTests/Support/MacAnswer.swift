@testable import KageMobileKit

/// What becomes of a message that isn't sent.
nonisolated enum MacAnswer {
  case said(DeviceSayOutcome)
  case failed(TypingActionProblem)
  /// The gate says no before it looks at the message.
  case refused(DeviceGateRefusal)

  /// Every reason the app has words of its own for. A new one doesn't compile until it has its place here.
  static let all: [Self] = {
    let obstacles = Array(sequence(first: DeviceSayObstacle.waiting, next: after))
    return obstacles.map { .said(.notTyped($0)) } + obstacles.map { .said(.keysOnly($0)) }
      + (problems + outdated).map(Self.failed) + refusals
  }()

  /// A connection's own words can be of any length.
  static let long = Self.failed(
    .notReached(String(repeating: "The Mac at the end of this connection didn't answer. ", count: 12)))

  /// Every reason, a few at a time: each one takes 0.7 s of the app's clock, on which a silent Mac is soon given up.
  static var inPartsWithinAQuietConnectionsPatience: [[Self]] {
    let answers = all + [.long]
    return stride(from: 0, to: answers.count, by: 12).map { Array(answers[$0..<min($0 + 12, answers.count)]) }
  }

  private static func after(_ obstacle: DeviceSayObstacle) -> DeviceSayObstacle? {
    switch obstacle {
    case .waiting: .notRunning
    case .notRunning: .notReady
    case .notReady: .otherConversation
    case .otherConversation: .toolsKeepComing
    case .toolsKeepComing: .outOfTime
    case .outOfTime: .anotherMessage
    case .anotherMessage: .promptUnreadable
    case .promptUnreadable: .twoDrafts
    case .twoDrafts: .promptDiffers
    case .promptDiffers: .whiteSpace
    case .whiteSpace: .markUnknown
    case .markUnknown: .empty
    case .empty: .command
    case .command: .tooLong
    case .tooLong: nil
    }
  }

  /// What the app says of a message it takes back right before it goes.
  private static var outdated: [TypingActionProblem] {
    [
      .outdated(ChatSendState.Notice.somethingCameBetween),
      .outdated("The chat this file belongs to isn't shown any more."),
    ]
  }

  private static let refusals: [Self] = [
    .noCommand, .malformed, .unknownAction, .needsTypingKey, .unknownTarget, .otherPullRequest, .unknownDevice,
    .needsTerminal, .notAnImage, .kageNotRunning, .connectionNotRecorded, .kageUnreadable, .imageTooLarge,
    .imageStoppedArriving, .sessionTooOld, .unknownFolder, .failed,
  ].map(isListed)

  /// A new refusal doesn't compile until it is named here, and belongs in the list above then.
  private static func isListed(_ refusal: DeviceGateRefusal) -> Self {
    switch refusal {
    case .noCommand, .malformed, .unknownAction, .needsTypingKey, .unknownTarget, .otherPullRequest, .unknownDevice,
      .needsTerminal, .notAnImage, .kageNotRunning, .connectionNotRecorded, .kageUnreadable, .imageTooLarge,
      .imageStoppedArriving, .sessionTooOld, .unknownFolder, .failed:
      .refused(refusal)
    }
  }

  private static var problems: [TypingActionProblem] {
    Array(sequence(first: TypingActionProblem.notConfirmed, next: after))
  }

  private static func after(_ problem: TypingActionProblem) -> TypingActionProblem? {
    switch problem {
    case .notConfirmed: .busy
    case .busy: .macUnavailable
    case .macUnavailable: .outdated("The conversation changed since this file was opened. Send it from the chat.")
    case .outdated: .notReached("This Mac can't be reached.")
    case .notReached, .interrupted: nil
    }
  }
}
