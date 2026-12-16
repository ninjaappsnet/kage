import ComposableArchitecture

extension TypingContent {
  init(_ typing: TypingLockFeature.State) {
    let lock: Lock =
      switch typing.lock {
      case .locked: .locked
      case .asking: .asking
      case .unlocked: .unlocked
      }
    self.init(lock: lock, isReady: typing.isReady, reason: Self.reason(typing))
  }

  private static func reason(_ typing: TypingLockFeature.State) -> String? {
    switch typing.lock {
    case .locked: return typing.problem ?? typing.photoProblem
    case .asking: return nil
    case .unlocked: break
    }
    if let problem = typing.photoProblem { return problem }
    if let attach = typing.attach, attach.photosOnTheirWay > 0 {
      return attach.photosOnTheirWay == 1 ? "Sending a photo…" : "Sending \(attach.photosOnTheirWay) photos…"
    }
    guard typing.surroundings.shown != nil else { return nil }
    guard typing.attach?.open != nil else { return "Opening the session for typing…" }
    return typing.surroundings.isLive ? nil : "The screen isn't live, so nothing is sent."
  }
}

extension Store where State == TypingLockFeature.State, Action == TypingLockFeature.Action {
  /// Returns whether the input was handed to the session it was made for.
  func type(_ input: TypingInput, for session: TypingLockFeature.Target?) -> Bool {
    let before = withState(\.inputsWritten)
    send(.input(input, for: session))
    return withState(\.inputsWritten) != before
  }

  func typingActions(for session: TypingLockFeature.Target?) -> TypingActions {
    TypingActions(
      unlock: { self.send(.unlockTapped) }, lock: { self.send(.lockTapped) }, input: { self.type($0, for: session) },
      coverChanged: { self.send(.coverChanged($0)) }, pickPhotos: { self.pickPhotos() })
  }

  private func pickPhotos() -> ([ChosenImage]) -> Void {
    guard let session = withState(\.surroundings.shown) else { return { _ in } }
    return { self.send(.photosChosen($0, for: session)) }
  }
}
