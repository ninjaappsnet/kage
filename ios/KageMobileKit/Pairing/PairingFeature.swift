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
    /// Where pairing goes on if its key failed only because the Face ID it was given went with the lock.
    var stepTheKeyFailedAt: Step?

    public init(deviceName: String, isAllowed: Bool) {
      self.deviceName = deviceName
      self.isAllowed = isAllowed
    }
  }

  @CasePathable
  public enum Action {
    case inviteScanned(String)
    case requestAnswered(Result<String, any Error>)
    case macConfirmed(MacSnapshot)
    case pairingFailed(any Error)
    case startOverTapped
    case allowedChanged(Bool)
    case delegate(Delegate)

    public enum Delegate: Equatable, Sendable {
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

  private enum CancelID { case pairing }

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
        return goOn(state)

      case .requestAnswered(.success(let code)):
        guard state.invite != nil else { return .none }
        state.step = .showingCode(code)
        return goOn(state)

      case .requestAnswered(.failure(let error)), .pairingFailed(let error):
        state.stepTheKeyFailedAt = Self.isKeyUnusable(error) ? state.step : nil
        state.step = .failed(Self.message(error))
        return .none

      case .macConfirmed(let snapshot):
        guard let invite = state.invite else { return .none }
        let paired = PairedMac(
          id: invite.id, macName: snapshot.machineName, endpoint: invite.endpoint, pairedAt: date.now)
        state.step = .paired(snapshot)
        return .run { [pairedMacList] send in
          let stored = try pairedMacList.add(paired)
          await send(.delegate(.paired(stored, snapshot)))
        } catch: { _, send in
          await send(.pairingFailed(Failure.notRemembered))
        }
        .cancellable(id: CancelID.pairing, cancelInFlight: true)

      case .startOverTapped:
        state.invite = nil
        state.stepTheKeyFailedAt = nil
        state.step = .scanning
        return .cancel(id: CancelID.pairing)

      case .allowedChanged(let isAllowed):
        state.isAllowed = isAllowed
        return isAllowed ? goOn(state) : pause(&state)

      case .delegate:
        return .none
      }
    }
  }

  private func goOn(_ state: State) -> Effect<Action> {
    guard state.isAllowed, let invite = state.invite else { return .none }
    switch state.step {
    case .sendingRequest: return sendRequest(invite, deviceName: state.deviceName)
    case .showingCode: return awaitConfirmation(invite)
    case .scanning, .paired, .failed: return .none
    }
  }

  private func pause(_ state: inout State) -> Effect<Action> {
    if let step = state.stepTheKeyFailedAt {
      state.step = step
      state.stepTheKeyFailedAt = nil
    }
    switch state.step {
    case .sendingRequest, .showingCode: return .cancel(id: CancelID.pairing)
    case .scanning, .paired, .failed: return .none
    }
  }

  private func sendRequest(_ invite: DevicePairingInvite, deviceName: String) -> Effect<Action> {
    let name = String(deviceName.prefix(Self.longestDeviceName))
    return .run { [deviceKeys, macConnection, pairedMacList, date] send in
      await send(
        .requestAnswered(
          Result {
            guard invite.expiresAt > date.now else { throw Failure.inviteExpired }
            let keys = try await Self.keysToPairWith(deviceKeys, list: pairedMacList)
            return try await Self.sendRequest(invite, deviceName: name, keys: keys, connection: macConnection)
          }))
    }
    .cancellable(id: CancelID.pairing, cancelInFlight: true)
  }

  private func awaitConfirmation(_ invite: DevicePairingInvite) -> Effect<Action> {
    .run { [deviceKeys, macConnection, clock, date] send in
      await send(
        try await Self.awaitConfirmation(
          invite, keys: deviceKeys, connection: macConnection, clock: clock, now: { date.now }))
    } catch: { error, send in
      await send(.pairingFailed(error))
    }
    .cancellable(id: CancelID.pairing, cancelInFlight: true)
  }

  private static func keysToPairWith(_ keys: DeviceKeysClient, list: PairedMacList) async throws -> DeviceKeys {
    guard let macs = try? list.macs(), macs.isEmpty else { return try await keys.keys() }
    return try await keys.freshKeys()
  }

  private static func sendRequest(
    _ invite: DevicePairingInvite, deviceName: String, keys: DeviceKeys, connection: MacConnectionClient
  ) async throws -> String {
    let request = DevicePairingRequest(name: deviceName, view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: invite.key))
    let answer = try await connection.run(request.command, invite.endpoint, pairingKey)
    guard answer.exitStatus == 0 else { throw Failure.requestRefused }
    return DevicePairingCode.code(pairingID: invite.id, view: request.view, typing: request.typing)
  }

  private static func awaitConfirmation(
    _ invite: DevicePairingInvite, keys: DeviceKeysClient, connection: MacConnectionClient,
    clock: any Clock<Duration>, now: @Sendable () -> Date
  ) async throws -> Action {
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: invite.key))
    try await waitForWindowToClose(invite, pairingKey: pairingKey, connection: connection, clock: clock, now: now)
    let viewKey = try await keys.keys().view.signingKey
    let answer: KageSSHOutput
    do {
      answer = try await connection.run(DeviceGateRequest.snapshot.command, invite.endpoint, viewKey)
    } catch KageSSHError.notAccepted {
      throw Failure.windowClosed
    } catch KageSSHError.keyUnusable {
      throw Failure.keyUnusable
    }
    guard answer.exitStatus == 0, let snapshot = try? MacSnapshot.decode(answer.output) else {
      throw Failure.unreadableSnapshot
    }
    return .macConfirmed(snapshot)
  }

  private static func waitForWindowToClose(
    _ invite: DevicePairingInvite, pairingKey: NIOSSHPrivateKey, connection: MacConnectionClient,
    clock: any Clock<Duration>, now: @Sendable () -> Date
  ) async throws {
    while true {
      try await clock.sleep(for: confirmationPollInterval)
      do {
        try await connection.authenticate(invite.endpoint, pairingKey)
      } catch KageSSHError.notAccepted {
        return
      } catch let error as KageSSHError where error != .hostIdentityChanged {
        guard now() <= invite.expiresAt else { throw Failure.windowClosed }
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
