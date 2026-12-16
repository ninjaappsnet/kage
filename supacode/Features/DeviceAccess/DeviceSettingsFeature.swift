import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

@Reducer
struct DeviceSettingsFeature {
  @ObservableState
  struct State: Equatable {
    var devices: [PairedDevice] = []
    var listFailure: String?
    var addFailure: String?
    var pairing: Pairing?
    var isStarting = false
    @Presents var alert: AlertState<Action.Alert>?

    var canAddDevice: Bool { pairing == nil && !isStarting }
  }

  struct Pairing: Equatable {
    var offer: DeviceAccessOffer
    var code = ""
    var failure: String?
    var isConfirming = false
    var isClosing = false
    var isClosed = false
  }

  enum Action {
    case task
    case sweepOnLaunch
    case devicesLoaded(Result<[PairedDevice], any Error>)
    case addDeviceTapped
    case pairingStarted(Result<DeviceAccessOffer, any Error>)
    case codeChanged(String)
    case confirmTapped
    case confirmFinished(window: UUID, Result<PairedDevice, any Error>)
    case cancelTapped
    case cancelFinished(window: UUID, Result<Void, any Error>)
    case windowExpired(UUID)
    case removeTapped(PairedDevice)
    case removeFinished(Result<UUID, any Error>)
    case alert(PresentationAction<Alert>)

    @CasePathable
    enum Alert: Equatable {
      case confirmRemove(UUID)
    }
  }

  private nonisolated enum CancelID: Hashable, Sendable {
    case window
    case list
  }

  private nonisolated static let logger = SupaLogger("DeviceAccess")

  @Dependency(\.deviceAccessClient) private var client
  @Dependency(\.continuousClock) private var clock
  @Dependency(\.date.now) private var now

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        return loadDevices()

      case .sweepOnLaunch:
        return .run { [client] _ in
          do {
            try await client.sweepExpiredPairings()
          } catch {
            Self.logger.error("Sweeping expired pairing windows failed: \(error.localizedDescription)")
          }
        }

      case .devicesLoaded(.success(let devices)):
        state.devices = devices
        state.listFailure = nil
        return .none

      case .devicesLoaded(.failure(let error)):
        state.listFailure = error.localizedDescription
        return .none

      case .addDeviceTapped:
        guard state.canAddDevice else { return .none }
        state.isStarting = true
        state.addFailure = nil
        return .run { [client] send in
          await send(.pairingStarted(Result { try await client.startPairing() }))
        }

      case .pairingStarted(.success(let offer)):
        state.isStarting = false
        state.pairing = Pairing(offer: offer)
        let remaining = max(0, offer.expiresAt.timeIntervalSince(now))
        return .run { [clock] send in
          try await clock.sleep(for: .seconds(remaining))
          await send(.windowExpired(offer.id))
        }
        .cancellable(id: CancelID.window, cancelInFlight: true)

      case .pairingStarted(.failure(let error)):
        state.isStarting = false
        state.addFailure = error.localizedDescription
        return .none

      case .codeChanged(let text):
        guard var pairing = state.pairing, !pairing.isClosed else { return .none }
        pairing.code = String(text.filter { $0.isASCII && $0.isNumber }.prefix(DevicePairingCode.length))
        pairing.failure = nil
        state.pairing = pairing
        return .none

      case .confirmTapped:
        guard var pairing = state.pairing, !pairing.isConfirming, !pairing.isClosing, !pairing.isClosed,
          pairing.code.count == DevicePairingCode.length
        else { return .none }
        pairing.isConfirming = true
        pairing.failure = nil
        state.pairing = pairing
        let (id, code) = (pairing.offer.id, pairing.code)
        return .run { [client] send in
          await send(.confirmFinished(window: id, Result { try await client.confirmPairing(id, code) }))
        }

      case .confirmFinished(let window, .success):
        guard state.pairing?.offer.id == window else { return loadDevices() }
        state.pairing = nil
        return .merge(.cancel(id: CancelID.window), loadDevices())

      case .confirmFinished(let window, .failure(let error)):
        guard var pairing = state.pairing, pairing.offer.id == window, !pairing.isClosed else { return .none }
        pairing.isConfirming = false
        pairing.failure = error.localizedDescription
        let problem = error as? DevicePairingProblem
        pairing.isClosed = problem == .windowClosed || problem == .noWindow
        state.pairing = pairing
        return pairing.isClosed ? .cancel(id: CancelID.window) : .none

      case .cancelTapped:
        guard var pairing = state.pairing, !pairing.isClosing else { return .none }
        guard !pairing.isClosed else {
          state.pairing = nil
          return .cancel(id: CancelID.window)
        }
        pairing.isClosing = true
        pairing.failure = nil
        state.pairing = pairing
        let id = pairing.offer.id
        return .run { [client] send in
          await send(.cancelFinished(window: id, Result { try await client.cancelPairing(id) }))
        }

      case .cancelFinished(let window, .success), .cancelFinished(let window, .failure(DevicePairingProblem.noWindow)):
        guard state.pairing?.offer.id == window else { return .none }
        state.pairing = nil
        return .cancel(id: CancelID.window)

      case .cancelFinished(let window, .failure(let error)):
        guard var pairing = state.pairing, pairing.offer.id == window else { return .none }
        pairing.isClosing = false
        if !pairing.isClosed { pairing.failure = error.localizedDescription }
        state.pairing = pairing
        return .none

      case .windowExpired(let window):
        guard var pairing = state.pairing, pairing.offer.id == window else { return .none }
        pairing.isClosed = true
        pairing.isConfirming = false
        pairing.failure = DevicePairingProblem.windowClosed.errorDescription
        state.pairing = pairing
        return .run { [client] _ in
          do {
            try await client.sweepExpiredPairings()
          } catch {
            Self.logger.error("Sweeping expired pairing windows failed: \(error.localizedDescription)")
          }
        }

      case .removeTapped(let device):
        state.alert = .removeDevice(device)
        return .none

      case .alert(.presented(.confirmRemove(let id))):
        return .run { [client] send in
          await send(
            .removeFinished(
              Result {
                try await client.removeDevice(id)
                return id
              }))
        }

      case .alert:
        return .none

      case .removeFinished(.success):
        return loadDevices()

      case .removeFinished(.failure(let error)):
        state.listFailure = error.localizedDescription
        return .none
      }
    }
    .ifLet(\.$alert, action: \.alert)
  }

  private func loadDevices() -> Effect<Action> {
    .run { [client] send in
      await send(.devicesLoaded(Result { try await client.devices() }))
    }
    .cancellable(id: CancelID.list, cancelInFlight: true)
  }
}
