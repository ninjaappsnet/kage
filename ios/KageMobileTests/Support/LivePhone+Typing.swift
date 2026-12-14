import ComposableArchitecture
import Foundation

@testable import KageMobileKit

extension LivePhone {
  var typing: TypingContent { store.withState { TypingContent($0.projects.typing) } }

  func send(_ action: TypingLockFeature.Action) { store.send(.projects(.typing(action))) }

  private var controls: TypingActions {
    let typing = store.scope(state: \.projects.typing, action: \.projects.typing)
    return typing.typingActions(for: typing.withState(\.surroundings.shown))
  }

  @discardableResult
  func type(_ text: String) -> Bool { controls.input(.paste(text, pressesReturn: false)) }

  func choosePhotos(_ photos: [ChosenImage]) {
    controls.pickPhotos()(photos)
  }

  func isReadyToType(within seconds: Double = 20) async -> Bool {
    await becomes(within: seconds) { self.typing.isReady }
  }

  func unlocksTyping() async -> Bool {
    send(.unlockTapped)
    return await isReadyToType()
  }
}

extension PairedPhone {
  /// The same phone with another typing key, which the Mac doesn't know yet.
  func withOwnTypingKey() -> PairedPhone {
    let typing = SoftwareDeviceKeys.make().typing
    return PairedPhone(
      bench: bench, mac: mac, keys: DeviceKeys(view: keys.view, typing: typing), deviceID: deviceID,
      gateCommand: gateCommand)
  }

  func allowTypingKey(to access: DeviceAccess) throws {
    let command = gateCommand.replacing("--access view", with: "--access \(access.rawValue)")
    try bench.authorize(
      keys.typing.publicKey, command: command, options: access == .typing ? "restrict,pty" : "restrict")
  }
}
