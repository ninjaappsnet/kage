import ComposableArchitecture
import Foundation
import SwiftUI

/// The app's root: pairing while no Mac is paired, else the projects of every paired Mac.
@Reducer
public struct AppFeature {
  enum Root: Equatable {
    case locked
    case opening
    case unreadable
    case pairing
    case projects
  }

  enum MacList: Equatable {
    case unread
    case unreadable
    case read
  }

  @ObservableState
  public struct State: Equatable {
    var deviceName: String
    var macList = MacList.unread
    var lock = AppLockFeature.State()
    var projects = ProjectsFeature.State()
    var pairing: PairingFeature.State?

    public init(deviceName: String) {
      self.deviceName = deviceName
      projects.isAllowed = lock.isOpen
    }

    var root: Root {
      switch macList {
      case _ where !lock.isOpen: .locked
      case _ where !projects.shownMacs.isEmpty: .projects
      case _ where pairing != nil: .pairing
      case .unreadable: .unreadable
      case .unread, .read: .opening
      }
    }

    var shownAlert: AlertState<ProjectsFeature.Action.Alert>? {
      lock.isOpen && !projects.hasNewsOnTop ? projects.alert : nil
    }

    var isAddingMac: Bool { root == .projects && pairing != nil }

    fileprivate var hasPairingSheet: Bool { pairing != nil && !projects.shownMacs.isEmpty }
  }

  @CasePathable
  public enum Action {
    case scenePhaseChanged(ScenePhase)
    case lock(AppLockFeature.Action)
    case readAgainTapped
    case macsRead(Result<[PairedMac], any Error>)
    case pairAnotherMacTapped
    case addingMacChanged(Bool)
    case projects(ProjectsFeature.Action)
    case pairing(PairingFeature.Action)
    /// Names the invite of the pairing the Mac was confirmed in: a Mac paired before is stored under its earlier id.
    case macStored(invite: UUID, Result<PairedMac, any Error>, MacSnapshot)
  }

  @Dependency(\.pairedMacList) var pairedMacList

  public init() {}

  public var body: some ReducerOf<Self> { unlocked.signingWithAppPass() }

  @ReducerBuilder<State, Action> private var unlocked: some Reducer<State, Action> {
    Scope(state: \.lock, action: \.lock) { AppLockFeature() }
    Scope(state: \.projects, action: \.projects) { ProjectsFeature() }
    Reduce { state, action in
      switch action {
      case .scenePhaseChanged(.active):
        let asking = AppLockFeature().reduce(into: &state.lock, action: .cameOnScreen).map(Action.lock)
        let connecting = Effect<Action>.send(.projects(.onScreenChanged(true)))
        return .merge(asking, state.macList == .read ? connecting : .concatenate(connecting, read()))

      case .scenePhaseChanged(.background):
        return .concatenate(
          AppLockFeature().reduce(into: &state.lock, action: .leftScreen).map(Action.lock),
          ProjectsFeature().reduce(into: &state.projects, action: .onScreenChanged(false)).map(Action.projects),
          allowWhatTheLockAllows(&state))

      case .scenePhaseChanged:
        return .none

      case .readAgainTapped:
        return read()

      case .macsRead(.success(let macs)):
        guard state.macList != .read else { return .none }
        state.macList = .read
        return ProjectsFeature().reduce(into: &state.projects, action: .macsRead(macs)).map(Action.projects)

      case .macsRead(.failure(let error)):
        SupaLogger("PairedMacs").error("The list of Macs couldn't be read: \(error)")
        if state.macList == .unread { state.macList = .unreadable }
        return .none

      case .pairAnotherMacTapped, .projects(.addMacTapped):
        if state.pairing == nil { state.pairing = newPairing(state) }
        return .none

      case .lock(.answered):
        return allowWhatTheLockAllows(&state)

      case .addingMacChanged(false) where !state.lock.isOpen:
        return .none

      case .addingMacChanged(false):
        closePairing(&state)
        return .none

      case .pairing(.delegate(.paired(let mac, let snapshot))):
        return .run { [pairedMacList] send in
          await send(.macStored(invite: mac.id, Result { try pairedMacList.add(mac) }, snapshot))
        }

      case .macStored(let invite, .success(let mac), let snapshot):
        if state.pairing?.invite?.id == invite { closePairing(&state) }
        return ProjectsFeature().reduce(into: &state.projects, action: .macPaired(mac, snapshot)).map(Action.projects)

      case .macStored(let invite, .failure, _):
        return state.pairing?.invite?.id == invite ? .send(.pairing(.macNotStored)) : .none

      case .addingMacChanged, .lock, .projects, .pairing:
        return .none
      }
    }
    .ifLet(\.pairing, action: \.pairing) { PairingFeature() }
    Reduce { state, _ in
      if state.macList == .read, state.projects.shownMacs.isEmpty, state.pairing == nil {
        state.pairing = newPairing(state)
      }
      return tellProjectsOfThePairingSheet(&state)
    }
  }

  private func closePairing(_ state: inout State) {
    state.pairing?.cutOff()
    state.pairing = nil
  }

  private func tellProjectsOfThePairingSheet(_ state: inout State) -> Effect<Action> {
    let isShown = state.hasPairingSheet
    guard state.projects.isAddingMacShown != isShown else { return .none }
    return ProjectsFeature().reduce(into: &state.projects, action: .addingMacShownChanged(isShown))
      .map(Action.projects)
  }

  private func allowWhatTheLockAllows(_ state: inout State) -> Effect<Action> {
    let isOpen = state.lock.isOpen
    guard state.projects.isAllowed != isOpen else { return .none }
    state.projects.pass = state.lock.pass
    let projects = ProjectsFeature().reduce(into: &state.projects, action: .allowedChanged(isOpen))
    return .merge(
      projects.map(Action.projects), state.pairing == nil ? .none : .send(.pairing(.allowedChanged(isOpen))))
  }

  private func newPairing(_ state: State) -> PairingFeature.State {
    PairingFeature.State(deviceName: state.deviceName, isAllowed: state.lock.isOpen)
  }

  private func read() -> Effect<Action> {
    .run { [pairedMacList] send in await send(.macsRead(Result { try pairedMacList.macs() })) }
  }
}
