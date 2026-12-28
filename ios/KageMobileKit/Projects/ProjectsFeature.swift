import ComposableArchitecture
import Foundation

/// The projects of every paired Mac, and the tab that is open.
@Reducer
public struct ProjectsFeature {
  public struct OpenTab: Hashable, Sendable {
    public var mac: PairedMac.ID
    public var tab: MacSnapshot.Tab.ID
  }

  @ObservableState
  public struct State: Equatable {
    var macs: IdentifiedArrayOf<MacConnectionFeature.State> = []
    var isOnScreen = false
    var isAllowed = true
    /// The Face ID that opened the app, which typing signs with too. Only the app's lock ends it.
    var pass: BiometricPass?
    var openTab: OpenTab?
    var typing = TypingLockFeature.State()
    /// Text written for a tab and not sent yet. Only in memory.
    var drafts: [OpenTab: String] = [:]
    @Presents var alert: AlertState<Action.Alert>?
    @Presents var files: FilesFeature.State?
    /// What a message in the open tab's chat names, shown over that chat.
    @Presents var named: FilesFeature.State?
    var tabs = TabsState()
    var alertQueue = AlertQueue()
    var unread = UnreadState()
    var pullRequests = PullRequestsState()
    var chatSend = ChatSendState()
    var push = PushState()
    var chatAnswer = ChatAnswerState()
    var chatStart = ChatStartState()
    var isAddingMacShown = false
    var sessionList = SessionListState()
    /// The tab whose message box takes no tap for a moment.
    var restingBox: OpenTab?
    var boxRestsBegun = 0

    public init() {}

    var shownMacs: [MacConnectionFeature.State] { macs.filter { !$0.isForgotten } }

    func viewed(on mac: PairedMac.ID) -> MacConnectionFeature.Viewed {
      guard let openTab else { return .projects }
      return openTab.mac == mac ? .tab(openTab.tab) : .elsewhere
    }
  }

  @CasePathable
  public enum Action {
    case onScreenChanged(Bool)
    case allowedChanged(Bool)
    case macsRead([PairedMac])
    case macPaired(PairedMac, MacSnapshot)
    case tabOpened(OpenTab?)
    case addMacTapped
    case addingMacShownChanged(Bool)
    case forgetTapped(PairedMac.ID)
    case forgetFinished(PairedMac.ID, Result<Void, any Error>)
    case alert(PresentationAction<Alert>)
    case macs(IdentifiedActionOf<MacConnectionFeature>)
    case filesTapped(FilesFeature.Worktree)
    case files(PresentationAction<FilesFeature.Action>)
    case namedFileTapped(FilesFeature.NamedFile)
    case named(PresentationAction<FilesFeature.Action>)
    case typing(TypingLockFeature.Action)
    case draftChanged(OpenTab, String)
    case tabs(TabsAction)
    case alertQueue(AlertQueueAction)
    case unread(UnreadAction)
    case pullRequests(PullRequestsAction)
    case chatSend(ChatSendAction)
    case push(PushAction)
    case forgetTold(PairedMac.ID)
    case chatAnswer(ChatAnswerAction)
    case chatStart(ChatStartAction)
    case sessionList(SessionListAction)
    case messageBox(MessageBoxAction)

    public enum Alert: Equatable, Sendable {
      case forgetConfirmed(PairedMac.ID)
      case closeTabConfirmed(OpenTab)
      case pullRequestConfirmed(PullRequestsAction.Ask)
    }
  }

  @Dependency(\.pairedMacList) var pairedMacList

  public init() {}

  public var body: some ReducerOf<Self> {
    QueuedAlerts(base: base)
  }

  @ReducerBuilder<State, Action>
  private var base: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .onScreenChanged(let isOnScreen):
        state.isOnScreen = isOnScreen
        let back = isOnScreen ? Effect<Action>.send(.typing(.cameBack)) : .none
        return .concatenate(tellEveryMac(state) { _ in .onScreenChanged(isOnScreen) }, back)

      case .allowedChanged(let isAllowed):
        state.isAllowed = isAllowed
        return tellEveryMac(state) { _ in .allowedChanged(isAllowed) }

      case .macsRead(let macs):
        for mac in macs where state.macs[id: mac.id] == nil { add(mac, snapshot: nil, to: &state) }
        return tellEveryMac(state) { _ in .onScreenChanged(state.isOnScreen) }

      case .macPaired(let mac, let snapshot):
        guard state.macs[id: mac.id] == nil else {
          return .send(.macs(.element(id: mac.id, action: .pairedAgain(mac))))
        }
        add(mac, snapshot: snapshot, to: &state)
        return .send(.macs(.element(id: mac.id, action: .onScreenChanged(state.isOnScreen))))

      case .tabOpened(let openTab):
        state.openTab = openTab
        return tellEveryMac(state) { .viewed(state.viewed(on: $0)) }

      case .addMacTapped:
        return .none

      case .addingMacShownChanged(let isShown):
        state.isAddingMacShown = isShown
        return .none

      case .forgetTapped(let id):
        guard let mac = state.macs[id: id], !state.push.forgetting.contains(id),
          !state.isAsking(where: { $0 == .forgetConfirmed(id) })
        else { return .none }
        state.ask(Self.forgetAlert(id, name: mac.mac.macName))
        return .none

      case .alert(.presented(.forgetConfirmed(let id))):
        return .send(.push(.forgetConfirmed(id)))

      case .forgetTold(let id):
        return .run { [pairedMacList] send in
          await send(.forgetFinished(id, Result { try pairedMacList.remove(id) }))
        }

      case .draftChanged(let tab, let text):
        guard state.macs[id: tab.mac]?.isForgotten == false else { return .none }
        state.drafts[tab] = text.isEmpty ? nil : text
        return .send(.typing(.used))

      case .forgetFinished(let id, .success):
        state.drafts = state.drafts.filter { $0.key.mac != id }
        let closing = Effect<Action>.send(.macs(.element(id: id, action: .forgotten)))
        return state.openTab?.mac == id ? .concatenate(.send(.tabOpened(nil)), closing) : closing

      case .forgetFinished(let id, .failure):
        if let mac = state.macs[id: id] { state.report(Self.notForgottenAlert(name: mac.mac.macName)) }
        return .none

      case .macs(.element(let id, .delegate(.disconnected))):
        guard let gone = state.macs.remove(id: id),
          let next = state.macs.first(where: { $0.mac.isSameMac(as: gone.mac) })
        else { return .none }
        return next.isHeldBack ? .send(.macs(.element(id: next.id, action: .earlierEntryGone))) : .none

      case .tabs, .alertQueue, .unread, .pullRequests, .chatSend, .push, .chatAnswer, .chatStart, .sessionList,
        .messageBox:
        return .none

      case .alert, .macs, .filesTapped, .files, .namedFileTapped, .named, .typing:
        return .none
      }
    }
    .forEach(\.macs, action: \.macs) { MacConnectionFeature() }
    .ifLet(\.$alert, action: \.alert)
    FilesPresenter()
    TabsPresenter()
    UnreadPresenter()
    PullRequestsPresenter()
    ChatSendPresenter()
    PushPresenter()
    ChatAnswerPresenter()
    ChatStartPresenter()
    MessageBoxRest()
    SessionListPresenter()
    Scope(state: \.typing, action: \.typing) { TypingLockFeature() }
    ChatStartWatch()
    Reduce { state, _ in
      let surroundings = TypingLockFeature.Surroundings(state)
      guard surroundings != state.typing.surroundings else { return .none }
      return TypingLockFeature().reduce(into: &state.typing, action: .surroundingsChanged(surroundings))
        .map(Action.typing)
    }
  }

  private func add(_ mac: PairedMac, snapshot: MacSnapshot?, to state: inout State) {
    let isHeldBack = state.macs.contains { $0.mac.isSameMac(as: mac) }
    state.macs.append(
      MacConnectionFeature.State(
        mac: mac, isAllowed: state.isAllowed, isHeldBack: isHeldBack, snapshot: snapshot,
        viewed: state.viewed(on: mac.id)))
  }

  private func tellEveryMac(
    _ state: State, _ action: (PairedMac.ID) -> MacConnectionFeature.Action
  ) -> Effect<Action> {
    .concatenate(state.macs.ids.map { .send(.macs(.element(id: $0, action: action($0)))) })
  }

  private static func forgetAlert(_ id: PairedMac.ID, name: String) -> AlertState<Action.Alert> {
    AlertState {
      TextState("Forget \(name)?")
    } actions: {
      ButtonState(role: .destructive, action: .forgetConfirmed(id)) { TextState("Forget This Mac") }
      ButtonState(role: .cancel) { TextState("Cancel") }
    } message: {
      TextState(
        """
        Its projects disappear from this device, and \(name) removes this device: it can't connect to \(name) or \
        get its notifications until you pair again.
        """)
    }
  }

  private static func notForgottenAlert(name: String) -> AlertState<Action.Alert> {
    AlertState {
      TextState("Couldn't Forget \(name)")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState("This device's Keychain didn't save the change. Try again.")
    }
  }
}
