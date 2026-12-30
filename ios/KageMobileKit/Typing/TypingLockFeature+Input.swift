import ComposableArchitecture
import Foundation

extension TypingLockFeature {
  static let tooLong = "Not typed: too long. At most 100 KB at once."

  func write(_ made: Made, _ state: inout State) -> Effect<Action> {
    let isMeantForWhatIsShown =
      made.turn == state.turn && made.session != nil && made.session == state.surroundings.shown && !state.isCovered
    guard isMeantForWhatIsShown else { return lockIfOverdue(&state) ?? .none }
    guard !made.input.isTooLong else {
      state.inputProblem = Self.tooLong
      return lockIfOverdue(&state) ?? .none
    }
    let isOverdue = isOverdue(state)
    guard !isOverdue, hand(made.input, &state) else { return made.isRepeat && !isOverdue ? .none : use(&state) }
    state.photoProblem = nil
    state.inputProblem = nil
    state.attach?.endsWithAPhoto = false
    return noteUse(&state)
  }

  func send(_ chosen: Chosen, _ state: inout State) -> Effect<Action> {
    if let locking = lockIfOverdue(&state) { return locking }
    let photos = chosen.photos
    guard !photos.isEmpty else { return .none }
    guard chosen.session == state.surroundings.shown else {
      state.photoProblem = Self.lost(photos.count, "sent", Self.sessionLeft)
      return .none
    }
    guard state.isReady, let attach = state.attach, let link = state.link?.open?.link else {
      state.photoProblem = "Nothing was sent: typing wasn't ready."
      return .none
    }
    state.photoProblem = nil
    state.attach?.photosOnTheirWay += photos.count
    let sending = Effect<Action>.run { send in
      for photo in photos {
        let path = await Result { try await Self.upload(photo, over: link, attach.photosPermit) }
        await send(.photoAnswered(PhotoAnswer(attach: attach.number, path: path)))
      }
    }
    return .merge(noteUse(&state), sending.cancellable(id: CancelID.photos(attach.number)))
  }

  func take(_ answer: PhotoAnswer, _ state: inout State) -> Effect<Action> {
    guard let attach = state.attach, attach.number == answer.attach, attach.photosOnTheirWay > 0 else { return .none }
    if let locking = lockIfOverdue(&state) { return locking }
    state.attach?.photosOnTheirWay -= 1
    switch answer.path {
    case .success(let path):
      if attach.endsWithAPhoto { _ = hand(.key(.typed(" ")), &state) }
      guard hand(.paste(path, pressesReturn: false), &state) else {
        state.photoProblem = "The photo is on the Mac but wasn't pasted: the screen wasn't live."
        return .none
      }
      state.attach?.endsWithAPhoto = true
    case .failure(let error):
      state.photoProblem = (error as? any LocalizedError)?.errorDescription ?? "The photo wasn't sent."
    }
    return .none
  }

  static func lost(_ photos: Int, _ undone: String, _ reason: String) -> String {
    photos == 1 ? "A photo wasn't \(undone): \(reason)." : "\(photos) photos weren't \(undone): \(reason)."
  }

  /// Writes to the session on screen now, or not at all.
  private func hand(_ input: TypingInput, _ state: inout State) -> Bool {
    guard state.isReady, let attach = state.attach, let open = attach.open else { return false }
    let bytes = terminalScreens.bytes(attach.target.mac, input)
    guard !bytes.isEmpty, open.attachment.write(bytes) else { return false }
    state.inputsWritten += 1
    return true
  }

  private static func upload(
    _ photo: ChosenImage, over link: MacLink, _ permit: SendPermit
  ) async throws -> String {
    try permit.check()
    let data: Data
    do {
      data = try await photo.data()
    } catch {
      throw PhotoUnreadable()
    }
    guard let format = DeviceImageFormat(content: data) else { throw ImageSendProblem.notAnImage }
    return try await link.upload(format, data, permit)
  }

  private struct PhotoUnreadable: LocalizedError {
    var errorDescription: String? { "This photo couldn't be read." }
  }
}
