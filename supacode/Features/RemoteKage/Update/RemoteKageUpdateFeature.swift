import ComposableArchitecture
import Foundation

/// Updating a remote host's Kage (`RemoteKageUpdate`): confirm, run, report.
@Reducer
struct RemoteKageUpdateFeature {
  @ObservableState
  struct State: Equatable {
    /// Hosts being updated, with the version they are going to.
    var inProgress: [RemoteKageHost.ID: String] = [:]
    /// The last update's result per host, until the next one starts.
    var outcomes: [RemoteKageHost.ID: Outcome] = [:]
    @Presents var alert: AlertState<Alert>?
    /// The host whose row presents `alert`, so only that row shows it.
    var confirmingHostID: RemoteKageHost.ID?
  }

  enum Outcome: Equatable, Sendable {
    case updated(String)
    case failed(String)
  }

  enum Alert: Equatable {
    case confirm(RemoteKageHost, version: String)
  }

  enum Action: Equatable {
    case updateTapped(RemoteKageHost, from: String?, target: String)
    case alert(PresentationAction<Alert>)
    case finished(RemoteKageHost.ID, Result<String, RemoteKageUpdateError>)
    case dismissOutcome(RemoteKageHost.ID)
    case delegate(Delegate)

    @CasePathable
    enum Delegate: Equatable {
      /// Poll the host now, so its new version shows.
      case hostUpdated(RemoteKageHost.ID)
    }
  }

  @Dependency(\.remoteKageUpdateClient) var client

  var body: some Reducer<State, Action> {
    Reduce(core)
      .ifLet(\.$alert, action: \.alert)
  }

  private func core(_ state: inout State, _ action: Action) -> Effect<Action> {
    switch action {
    case .updateTapped(let host, let from, let version):
      let current = from.map { "Kage \($0)" } ?? "an older Kage"
      state.confirmingHostID = host.id
      state.alert = AlertState {
        TextState("Update Kage on \(host.name)?")
      } actions: {
        ButtonState(action: .confirm(host, version: version)) {
          TextState("Update to \(version)")
        }
        ButtonState(role: .cancel) {
          TextState("Cancel")
        }
      } message: {
        TextState(
          """
          \(host.name) runs \(current). Kage \(version) is downloaded from GitHub on that Mac and checked \
          (checksum, signature, developer, Gatekeeper) before it replaces the installed app. Kage on \(host.name) \
          quits and starts again; terminal sessions keep running.
          """
        )
      }
      return .none

    case .alert(.presented(.confirm(let host, let version))):
      state.confirmingHostID = nil
      guard state.inProgress[host.id] == nil else { return .none }
      state.inProgress[host.id] = version
      state.outcomes[host.id] = nil
      return .run { [client] send in
        let result: Result<String, RemoteKageUpdateError>
        do {
          result = .success(try await client.update(host, version))
        } catch let error as RemoteKageUpdateError {
          result = .failure(error)
        } catch {
          result = .failure(RemoteKageUpdateError(message: error.localizedDescription))
        }
        await send(.finished(host.id, result))
      }

    case .alert:
      state.confirmingHostID = nil
      return .none

    case .finished(let hostID, .success(let version)):
      state.inProgress[hostID] = nil
      state.outcomes[hostID] = .updated(version)
      return .send(.delegate(.hostUpdated(hostID)))

    case .finished(let hostID, .failure(let error)):
      state.inProgress[hostID] = nil
      state.outcomes[hostID] = .failed(error.message)
      return .none

    case .dismissOutcome(let hostID):
      state.outcomes[hostID] = nil
      return .none

    case .delegate:
      return .none
    }
  }
}
