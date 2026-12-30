import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH

@Reducer
public struct PairingFeature {
  @ObservableState
  public struct State: Equatable {
    public enum Step: Equatable {
      case scanning
      case sendingRequest
      case showingCode(String)
      case paired(MacSnapshot)
      case failed(String)
    }

    public var deviceName: String
    public var step: Step = .scanning
    var invite: DevicePairingInvite?
    /// The app is open, so Macs may be asked.
    var isAllowed: Bool
    var attempt: SendPermit?
    /// Where pairing goes on if its key failed only because the Face ID it was given went with the lock.
    var stepTheKeyFailedAt: Step?

    public init(deviceName: String, isAllowed: Bool) {
      self.deviceName = deviceName
      self.isAllowed = isAllowed
    }

    fileprivate mutating func beginAttempt() -> SendPermit {
      cutOff()
      let permit = SendPermit()
      attempt = permit
      return permit
    }

    fileprivate mutating func endAttempt(_ permit: SendPermit) -> Bool {
      guard attempt == permit else { return false }
      attempt = nil
      return true
    }

    mutating func cutOff() {
      attempt?.withdraw()
      attempt = nil
    }
  }

  @CasePathable
  public enum Action: Sendable {
    case inviteScanned(String)
    case requestAnswered(SendPermit, code: String)
    case macConfirmed(SendPermit, MacSnapshot)
    case pairingFailed(SendPermit, any Error)
    case macNotStored
    case startOverTapped
    case allowedChanged(Bool)
    case delegate(Delegate)

    public enum Delegate: Equatable, Sendable {
      /// The Mac has added this device. Nothing has stored it yet.
      case paired(PairedMac, MacSnapshot)
    }
  }

  public enum Failure: LocalizedError, Equatable, Sendable {
    case notAnInvite
    case inviteExpired
    case requestRefused
    case windowClosed
    case unreadableSnapshot
    case notRemembered
    case keyUnusable

    public var errorDescription: String? {
      switch self {
      case .notAnInvite: "That isn't a Kage pairing code. On your Mac, open Settings → iPhone & iPad → Add Device."
      case .inviteExpired: "That pairing code has expired. Choose Add Device on your Mac again."
      case .requestRefused: "Your Mac didn't accept this request. Choose Add Device on your Mac again."
      case .windowClosed: "Pairing closed before the code was typed on your Mac. Choose Add Device on your Mac again."
      case .unreadableSnapshot: "Your Mac paired, but its answer couldn't be read. Update Kage on your Mac."
      case .notRemembered: "Your Mac paired, but its details couldn't be saved. Choose Add Device on your Mac again."
      case .keyUnusable:
        "Your Mac paired, but this device couldn't use its key. Choose Add Device on your Mac again. If Face ID or "
          + "Touch ID was set up again, first forget every Mac on this device."
      }
    }
  }

  private enum CancelID: Hashable { case attempt(SendPermit) }

  public static let confirmationPollInterval: Duration = .seconds(2)
  static let longestDeviceName = 64

  @Dependency(\.continuousClock) var clock
  @Dependency(\.date) var date
  @Dependency(\.deviceKeys) var deviceKeys
  @Dependency(\.macConnection) var macConnection
  @Dependency(\.pairedMacList) var pairedMacList

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .inviteScanned(let text):
        guard case .scanning = state.step else { return .none }
        guard let invite = DevicePairingInvite(text: text) else {
          state.step = .failed(Self.message(Failure.notAnInvite))
          return .none
        }
        guard invite.expiresAt > date.now else {
          state.step = .failed(Self.message(Failure.inviteExpired))
          return .none
        }
        state.invite = invite
        state.step = .sendingRequest
        return goOn(&state)

      case .requestAnswered(let permit, let code):
        guard state.endAttempt(permit) else { return .none }
        state.step = .showingCode(code)
        return goOn(&state)

      case .pairingFailed(let permit, let error):
        guard state.endAttempt(permit) else { return .none }
        state.stepTheKeyFailedAt = Self.isKeyUnusable(error) ? state.step : nil
        state.step = .failed(Self.message(error))
        return .none

      case .macConfirmed(let permit, let snapshot):
        guard state.endAttempt(permit), let invite = state.invite else { return .none }
        let paired = PairedMac(
          id: invite.id, macName: snapshot.machineName, endpoint: invite.endpoint, pairedAt: date.now)
        state.step = .paired(snapshot)
        return .send(.delegate(.paired(paired, snapshot)))

      case .macNotStored:
        state.step = .failed(Self.message(Failure.notRemembered))
        return .none

      case .startOverTapped:
        state.invite = nil
        state.stepTheKeyFailedAt = nil
        state.step = .scanning
        return cutOff(&state)

      case .allowedChanged(let isAllowed):
        state.isAllowed = isAllowed
        return isAllowed ? goOn(&state) : pause(&state)

      case .delegate:
        return .none
      }
    }
  }

  private func goOn(_ state: inout State) -> Effect<Action> {
    guard state.isAllowed, let invite = state.invite else { return .none }
    switch state.step {
    case .sendingRequest: return sendRequest(invite, deviceName: state.deviceName, state.beginAttempt())
    case .showingCode: return awaitConfirmation(invite, state.beginAttempt())
    case .scanning, .paired, .failed: return .none
    }
  }

  private func pause(_ state: inout State) -> Effect<Action> {
    if let step = state.stepTheKeyFailedAt {
      state.step = step
      state.stepTheKeyFailedAt = nil
    }
    return cutOff(&state)
  }

  private func cutOff(_ state: inout State) -> Effect<Action> {
    guard let permit = state.attempt else { return .none }
    state.cutOff()
    return .cancel(id: CancelID.attempt(permit))
  }

  private func sendRequest(
    _ invite: DevicePairingInvite, deviceName: String, _ permit: SendPermit
  ) -> Effect<Action> {
    let name = String(deviceName.prefix(Self.longestDeviceName))
    return attempt(permit) { [deviceKeys, macConnection, pairedMacList, date] in
      guard invite.expiresAt > date.now else { throw Failure.inviteExpired }
      let keys = try await Self.keysToPairWith(deviceKeys, list: pairedMacList)
      let mac = AskedMac(invite: invite, connection: macConnection, permit: permit)
      let code = try await Self.sendRequest(to: mac, deviceName: name, keys: keys)
      return .requestAnswered(permit, code: code)
    }
  }

  private func awaitConfirmation(_ invite: DevicePairingInvite, _ permit: SendPermit) -> Effect<Action> {
    attempt(permit) { [deviceKeys, macConnection, clock, date] in
      let mac = AskedMac(invite: invite, connection: macConnection, permit: permit)
      let snapshot = try await Self.awaitConfirmation(of: mac, keys: deviceKeys, clock: clock, now: { date.now })
      return .macConfirmed(permit, snapshot)
    }
  }

  private func attempt(
    _ permit: SendPermit, _ ask: @escaping @Sendable () async throws -> Action
  ) -> Effect<Action> {
    .run { send in
      try permit.check()
      let answer = try await ask()
      await Self.say(answer, permit, send)
    } catch: { error, send in
      await Self.say(.pairingFailed(permit, error), permit, send)
    }
    .cancellable(id: CancelID.attempt(permit))
  }

  /// Looks and sends in one step of the main actor, where every cut-off withdraws: a sheet that was closed has no state
  /// left that could tell an old answer apart.
  @MainActor
  private static func say(_ answer: Action, _ permit: SendPermit, _ send: Send<Action>) {
    guard (try? permit.check()) != nil else { return }
    send(answer)
  }

  private static func keysToPairWith(_ keys: DeviceKeysClient, list: PairedMacList) async throws -> DeviceKeys {
    guard let macs = try? list.macs(), macs.isEmpty else { return try await keys.keys() }
    return try await keys.freshKeys()
  }

  /// The Mac of one attempt. Everything asked of it goes under that attempt's permit.
  private struct AskedMac {
    let invite: DevicePairingInvite
    let connection: MacConnectionClient
    let permit: SendPermit

    func run(_ command: String, key: NIOSSHPrivateKey) async throws -> KageSSHOutput {
      try await connection.run(command, invite.endpoint, key, permit)
    }

    func authenticate(key: NIOSSHPrivateKey) async throws {
      try await connection.authenticate(invite.endpoint, key, permit)
    }
  }

  private static func sendRequest(
    to mac: AskedMac, deviceName: String, keys: DeviceKeys
  ) async throws -> String {
    let request = DevicePairingRequest(name: deviceName, view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: mac.invite.key))
    let answer = try await mac.run(request.command, key: pairingKey)
    guard answer.exitStatus == 0 else { throw Failure.requestRefused }
    return DevicePairingCode.code(pairingID: mac.invite.id, view: request.view, typing: request.typing)
  }

  private static func awaitConfirmation(
    of mac: AskedMac, keys: DeviceKeysClient, clock: any Clock<Duration>, now: @Sendable () -> Date
  ) async throws -> MacSnapshot {
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: mac.invite.key))
    try await waitForWindowToClose(of: mac, pairingKey: pairingKey, clock: clock, now: now)
    let viewKey = try await keys.keys().view.signingKey
    let answer: KageSSHOutput
    do {
      answer = try await mac.run(DeviceGateRequest.snapshot.command, key: viewKey)
    } catch KageSSHError.notAccepted {
      throw Failure.windowClosed
    } catch KageSSHError.keyUnusable {
      throw Failure.keyUnusable
    }
    guard answer.exitStatus == 0, let snapshot = try? MacSnapshot.decode(answer.output) else {
      throw Failure.unreadableSnapshot
    }
    return snapshot
  }

  private static func waitForWindowToClose(
    of mac: AskedMac, pairingKey: NIOSSHPrivateKey, clock: any Clock<Duration>, now: @Sendable () -> Date
  ) async throws {
    while true {
      try await clock.sleep(for: confirmationPollInterval)
      do {
        try await mac.authenticate(key: pairingKey)
      } catch KageSSHError.notAccepted {
        return
      } catch let error as KageSSHError where error != .hostIdentityChanged {
        guard now() <= mac.invite.expiresAt else { throw Failure.windowClosed }
      }
    }
  }

  private static func isKeyUnusable(_ error: any Error) -> Bool {
    if let failure = error as? Failure { return failure == .keyUnusable }
    return MacConnectionFeature.stopReason(error) == .keyUnusable
  }

  static func message(_ error: any Error) -> String {
    (error as? any LocalizedError)?.errorDescription ?? "Kage couldn't pair with your Mac."
  }
}

extension DevicePairingInvite {
  var endpoint: MacEndpoint {
    MacEndpoint(addresses: addresses, port: port, user: user, hostKeys: hostKeys)
  }
}
