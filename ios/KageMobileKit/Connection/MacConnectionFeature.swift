import ComposableArchitecture
import Foundation
import NIOSSH

/// The view connection to one paired Mac, modelled in formal/ios-connection/Connection.tla.
@Reducer
public struct MacConnectionFeature {
  public enum Phase: Hashable, Sendable {
    case idle
    case connecting
    case connected
    case waiting
    case stopped(StopReason)
  }

  public enum StopReason: Hashable, Sendable {
    case hostIdentityChanged
    case notAccepted
    case keyUnusable
  }

  public enum Viewed: Hashable, Sendable {
    case projects
    case tab(MacSnapshot.Tab.ID)
    case elsewhere
  }

  public struct Watch: Equatable, Sendable {
    var generation: Int
    var number: Int
  }

  public enum SnapshotAnswer: Equatable, Sendable {
    case snapshot(MacSnapshot)
    case unavailable(String)
  }

  public struct OpenLink: Equatable, Sendable {
    var generation: Int
    var link: MacLink

    public static func == (first: Self, second: Self) -> Bool { first.generation == second.generation }
  }

  public struct WatchedFrame: Equatable, Sendable {
    var watch: Watch
    var frame: SessionFrame
  }

  struct WatchOver: Equatable, Sendable {
    enum Reason: Hashable, Sendable {
      case sessionEnded
      case channelFailed
    }

    var reason: Reason
    var snapshotsAsked: Int
  }

  @ObservableState
  public struct State: Equatable, Identifiable {
    public var mac: PairedMac
    public var id: PairedMac.ID { mac.id }
    var isOnScreen: Bool
    var isAllowed: Bool
    var isForgotten = false
    var isHeldBack: Bool
    var phase = Phase.idle
    var generation = 0
    var isLinkOpen = false
    var link: OpenLink?
    var schedule = ReconnectSchedule()
    var isRetryDue = false
    var problem: String?
    var pulse = ConnectionPulse()
    var snapshotsAsked = 0
    var snapshot: MacSnapshot?
    var snapshotProblem: String?
    var viewed: Viewed
    var watchesStarted = 0
    var watch: Watch?
    /// The session the latest watch shows; the tab can have another one by now.
    var watchedSession: String?
    var watchOver: WatchOver?
    var screenFrom: Watch?
    /// How many snapshots had been asked for when the latest one came.
    var snapshotsAnswered = 0
    /// What the tab on screen shows, nil until a snapshot lists it.
    var face: TabFace?
    /// What the user switched tabs to, as long as the app runs.
    var chosenFaces: [MacSnapshot.Tab.ID: TabFace] = [:]
    /// The tabs this device had the Mac open for a new conversation, as long as the app runs.
    var startedChats: [MacSnapshot.Tab.ID: StartedChat] = [:]
    var chat = ChatFeature.State()

    init(
      mac: PairedMac, isOnScreen: Bool = false, isAllowed: Bool = true, isHeldBack: Bool = false,
      snapshot: MacSnapshot? = nil, viewed: Viewed = .projects
    ) {
      self.mac = mac
      self.isOnScreen = isOnScreen
      self.isAllowed = isAllowed
      self.isHeldBack = isHeldBack
      self.snapshot = snapshot
      self.viewed = viewed
    }

    var mayConnect: Bool { isOnScreen && isAllowed && !isForgotten && !isHeldBack }

    var viewedTab: MacSnapshot.Tab? {
      guard case .tab(let id) = viewed else { return nil }
      return snapshot?.tab(id)
    }
  }

  @CasePathable
  public enum Action: Sendable {
    case onScreenChanged(Bool)
    case allowedChanged(Bool)
    case viewed(Viewed)
    case tryAgainTapped
    case pairedAgain(PairedMac)
    case forgotten
    case earlierEntryGone
    case opened(OpenLink)
    case notOpened(Int, any Error)
    case closed(Int)
    case retryDue(Int)
    case beat(Int, hasHeard: Bool)
    case snapshotAnswered(Int, Result<SnapshotAnswer, any Error>)
    case frame(WatchedFrame)
    case watchFailed(Watch)
    case faceChosen(TabFace)
    case chat(ChatFeature.Action)
    case delegate(Delegate)

    public enum Delegate: Equatable, Sendable {
      case disconnected
    }
  }

  private struct KeyUnusable: Error {}

  private enum CancelID {
    case link
    case beats
    case snapshot
    case watch
    case retry
  }

  @Dependency(\.continuousClock) var clock
  @Dependency(\.deviceKeys) var deviceKeys
  @Dependency(\.macLink) var macLink
  @Dependency(\.terminalScreens) var terminalScreens

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .onScreenChanged(let isOnScreen):
        state.isOnScreen = isOnScreen
        return connectOrLeave(&state)

      case .allowedChanged(let isAllowed):
        state.isAllowed = isAllowed
        if !isAllowed, state.phase == .stopped(.keyUnusable) { state.phase = .idle }
        return connectOrLeave(&state)

      case .viewed(let viewed):
        return view(viewed, &state)

      case .tryAgainTapped:
        guard case .stopped = state.phase else { return .none }
        state.phase = .idle
        return connectIfPossible(&state)

      case .pairedAgain(let mac):
        state.mac = mac
        return .concatenate(disconnect(&state, to: .idle), connectIfPossible(&state))

      case .forgotten:
        state.isForgotten = true
        return .concatenate(disconnect(&state, to: .idle), sayDisconnected(state))

      case .earlierEntryGone:
        state.isHeldBack = false
        return connectIfPossible(&state)

      case .opened(let link):
        guard state.phase == .connecting, link.generation == state.generation else { return .none }
        state.phase = .connected
        state.link = link
        state.pulse = ConnectionPulse()
        state.problem = nil
        return .merge(beats(link), askForSnapshot(&state), startWatch(&state))

      case .notOpened(let generation, let error):
        guard generation == state.generation else { return .none }
        state.isLinkOpen = false
        guard state.phase == .connecting else { return afterClosing(&state) }
        guard let reason = Self.stopReason(error) else { return drop(&state, error) }
        return disconnect(&state, to: .stopped(reason))

      case .closed(let generation):
        guard generation == state.generation else { return .none }
        state.isLinkOpen = false
        guard state.phase == .connected else { return afterClosing(&state) }
        return drop(&state, KageSSHError.closed)

      case .retryDue(let generation):
        guard state.phase == .waiting, generation == state.generation else { return .none }
        state.isRetryDue = true
        return connectIfPossible(&state)

      case .beat(let generation, let hasHeard):
        guard state.phase == .connected, generation == state.generation else { return .none }
        let step = state.pulse.beat(isListShown: state.viewed == .projects, hasHeard: hasHeard)
        if state.pulse.hasStayedUp { state.schedule.startAgain() }
        switch step {
        case .wait: return .none
        case .ask: return askForSnapshot(&state)
        case .giveUp: return drop(&state, KageSSHError.noAnswer)
        }

      case .snapshotAnswered(let generation, let answer):
        guard state.phase == .connected, generation == state.generation else { return .none }
        state.pulse.answered()
        switch answer {
        case .success(.snapshot(let snapshot)):
          state.snapshot = snapshot
          state.snapshotProblem = nil
          state.snapshotsAnswered = state.snapshotsAsked
          state.noteListedChats()
          if state.face == nil, case .tab(let tab) = state.viewed { state.face = state.faceToOpen(tab) }
          if let over = state.watchOver, over.snapshotsAsked < state.snapshotsAsked,
            state.viewedTab?.runningSession != nil
          {
            state.watchOver = nil
          }
          return startWatch(&state)
        case .success(.unavailable(let problem)):
          state.snapshotProblem = problem
          return .none
        case .failure(let error):
          return drop(&state, error)
        }

      case .frame(let watched):
        guard watched.watch == state.watch else { return .none }
        terminalScreens.apply(state.id, watched.frame)
        switch watched.frame {
        case .screen: state.screenFrom = watched.watch
        case .output: break
        case .ended: endWatch(&state, .sessionEnded)
        }
        return .none

      case .watchFailed(let watch):
        guard watch == state.watch else { return .none }
        endWatch(&state, .channelFailed)
        return .none

      case .faceChosen(let face):
        return show(face, &state)

      case .chat, .delegate:
        return .none
      }
    }
    ChatPresenter()
  }

  private func connectOrLeave(_ state: inout State) -> Effect<Action> {
    guard !state.mayConnect else { return connectIfPossible(&state) }
    if case .stopped = state.phase { return .none }
    return disconnect(&state, to: .idle)
  }

  private func connectIfPossible(_ state: inout State) -> Effect<Action> {
    guard state.mayConnect, !state.isLinkOpen else { return .none }
    guard state.phase == .idle || (state.phase == .waiting && state.isRetryDue) else { return .none }
    state.phase = .connecting
    state.generation += 1
    state.isLinkOpen = true
    state.isRetryDue = false
    return keepLink(state.generation, to: state.mac.endpoint)
  }

  private func disconnect(_ state: inout State, to phase: Phase) -> Effect<Action> {
    state.phase = phase
    state.link = nil
    state.isRetryDue = false
    state.watch = nil
    if state.watchOver?.reason == .channelFailed { state.watchOver = nil }
    return .merge([CancelID.link, .beats, .snapshot, .watch, .retry].map { .cancel(id: $0) })
  }

  private func drop(_ state: inout State, _ error: any Error) -> Effect<Action> {
    state.problem = (error as? any LocalizedError)?.errorDescription ?? KageSSHError.closed.errorDescription
    let leaving = disconnect(&state, to: .waiting)
    let delay = state.schedule.nextDelay()
    let retry = Effect<Action>.run { [clock, generation = state.generation] send in
      try await clock.sleep(for: delay)
      await send(.retryDue(generation))
    }
    return .concatenate(leaving, retry.cancellable(id: CancelID.retry))
  }

  private func afterClosing(_ state: inout State) -> Effect<Action> {
    state.isForgotten ? sayDisconnected(state) : connectIfPossible(&state)
  }

  private func sayDisconnected(_ state: State) -> Effect<Action> {
    state.isLinkOpen ? .none : .send(.delegate(.disconnected))
  }

  private func view(_ viewed: Viewed, _ state: inout State) -> Effect<Action> {
    guard viewed != state.viewed else { return .none }
    leaveScreen(&state)
    state.viewed = viewed
    state.face = if case .tab(let tab) = viewed { state.faceToOpen(tab) } else { nil }
    return .concatenate(.cancel(id: CancelID.watch), startWatch(&state))
  }

  private func show(_ face: TabFace, _ state: inout State) -> Effect<Action> {
    guard case .tab(let tab) = state.viewed, state.face != nil, state.face != face else { return .none }
    leaveScreen(&state)
    state.chosenFaces[tab] = face
    state.face = face
    return .concatenate(.cancel(id: CancelID.watch), startWatch(&state))
  }

  private func leaveScreen(_ state: inout State) {
    if case .tab = state.viewed { terminalScreens.clear(state.id) }
    state.screenFrom = nil
    state.watch = nil
    state.watchOver = nil
  }

  private func startWatch(_ state: inout State) -> Effect<Action> {
    guard state.face == .terminal, let link = state.link?.link, state.watch == nil, state.watchOver == nil,
      let session = state.viewedTab?.runningSession
    else { return .none }
    state.watchesStarted += 1
    let watch = Watch(generation: state.generation, number: state.watchesStarted)
    state.watch = watch
    state.watchedSession = session
    return .run { send in
      for try await frame in link.watch(session) { await send(.frame(WatchedFrame(watch: watch, frame: frame))) }
      await send(.watchFailed(watch))
    } catch: { _, send in
      await send(.watchFailed(watch))
    }
    .cancellable(id: CancelID.watch, cancelInFlight: true)
  }

  private func endWatch(_ state: inout State, _ reason: WatchOver.Reason) {
    state.watch = nil
    state.watchOver = WatchOver(reason: reason, snapshotsAsked: state.snapshotsAsked)
  }

  private func askForSnapshot(_ state: inout State) -> Effect<Action> {
    guard let link = state.link else { return .none }
    state.pulse.asked()
    state.snapshotsAsked += 1
    return .run { send in
      let answer = await Result { SnapshotAnswer(try await link.link.run(.snapshot, .whileConnected)) }
      await send(.snapshotAnswered(link.generation, answer))
    }
    .cancellable(id: CancelID.snapshot, cancelInFlight: true)
  }

  private func beats(_ link: OpenLink) -> Effect<Action> {
    .run { [clock] send in
      var heard = 0
      for await _ in clock.timer(interval: ConnectionPulse.interval) {
        let traffic = link.link.traffic()
        await send(.beat(link.generation, hasHeard: traffic != heard))
        heard = traffic
      }
    }
    .cancellable(id: CancelID.beats, cancelInFlight: true)
  }

  private func keepLink(_ generation: Int, to endpoint: MacEndpoint) -> Effect<Action> {
    .run { [deviceKeys, macLink] send in
      let link: MacLink
      do {
        link = try await macLink.open(endpoint, try await Self.viewKey(deviceKeys))
      } catch {
        return await Self.sendThoughCancelled(.notOpened(generation, error), send)
      }
      await send(.opened(OpenLink(generation: generation, link: link)))
      await withTaskCancellationHandler {
        await link.closed()
      } onCancel: {
        Task { await link.close() }
      }
      await Self.sendThoughCancelled(.closed(generation), send)
    }
    .cancellable(id: CancelID.link)
  }

  private static func viewKey(_ keys: DeviceKeysClient) async throws -> NIOSSHPrivateKey {
    let key: NIOSSHPrivateKey
    do {
      key = try await keys.keys().view.signingKey
    } catch {
      throw KeyUnusable()
    }
    try Task.checkCancellation()
    return key
  }

  private static func sendThoughCancelled(_ action: Action, _ send: Send<Action>) async {
    await Task { await send(action) }.value
  }

  static func stopReason(_ error: any Error) -> StopReason? {
    switch error {
    case KageSSHError.hostIdentityChanged: .hostIdentityChanged
    case KageSSHError.notAccepted: .notAccepted
    case KageSSHError.keyUnusable: .keyUnusable
    case is KageSSHError, is CancellationError: nil
    default: .keyUnusable
    }
  }
}

extension MacConnectionFeature.SnapshotAnswer {
  private static let kageIsNotAnswering = 69

  init(_ output: KageSSHOutput) {
    if output.exitStatus == 0, let snapshot = try? MacSnapshot.decode(output.output) {
      self = .snapshot(snapshot)
    } else if output.exitStatus == Self.kageIsNotAnswering {
      self = .unavailable("Kage isn't running on this Mac.")
    } else {
      self = .unavailable("This Mac's answer couldn't be read. Update Kage on it.")
    }
  }
}
