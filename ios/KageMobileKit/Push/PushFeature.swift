import ComposableArchitecture
import Foundation

/// Notifications from the paired Macs: the switch of each, registering with it, and opening a tapped one.
@ObservableState
struct PushState: Equatable {
  enum Change: Equatable {
    case askingPermission
    case makingKey
    case waitingForToken
    case telling(TypingAction.ID, DeviceGateRequest)
  }

  struct Tap: Equatable {
    var tap: PushNotificationText.Tap
    /// How many snapshots its Mac had been asked for when the tap could first be looked at.
    var asked: Int?
  }

  var keys: [PairedMac.ID: PushRecord] = [:]
  var isRead = false
  var token: Data?
  /// The Mac whose notification settings are shown.
  var settings: PairedMac.ID?
  var permission = PushPermission.notAsked
  var changes: [PairedMac.ID: Change] = [:]
  /// Macs being forgotten: their removal is on its way to them.
  var forgetting: Set<PairedMac.ID> = []
  /// Macs being forgotten that couldn't confirm the removal, with the name to say so under.
  var unconfirmed: [PairedMac.ID: String] = [:]
  var problems: [PairedMac.ID: String] = [:]
  /// The connection of each Mac in which the app last told it something by itself.
  var tried: [PairedMac.ID: Int] = [:]
  var tap: Tap?
  /// Set in the step right after a use typing has seen, the only step in which the app tells a Mac by itself.
  var mayTellByItself = false
  /// A tab opened from a notification, to be shown as the chat once its Mac shows it.
  var chat: Chat?

  struct Chat: Equatable {
    var tab: ProjectsFeature.OpenTab
    var wasOpen = false
  }

  var isTelling: Bool { changes.values.contains { if case .telling = $0 { true } else { false } } }
}

@CasePathable
public enum PushAction: Sendable {
  case settingsShown(PairedMac.ID?)
  case switchChanged(PairedMac.ID, Bool)
  case tokenArrived(Data)
  case tokenFailed(String)
  case opened(PushNotificationText.Tap)
  case forgetConfirmed(PairedMac.ID)
  case keysRead(Result<[PushRecord], any Error>)
  case permissionRead(PushPermission)
  case permissionAnswered(PairedMac.ID, Bool)
  case keyMade(PairedMac.ID, Result<PushRecord, any Error>)
  case keyStored(PairedMac.ID, Result<PushRecord?, any Error>)
  /// The person used the app, and typing has taken that use: this presenter sees an action before typing does.
  case used
}

struct PushPresenter: Reducer {
  @Dependency(\.pushKeys) var pushKeys
  @Dependency(\.pairedMacList) var pairedMacList
  @Dependency(\.pushNotifications) var notifications
  @Dependency(\.uuid) var uuid

  var body: some Reducer<ProjectsFeature.State, ProjectsFeature.Action> {
    Reduce { state, action in
      let effect = reduce(&state, action)
      return .merge(effect, carryOn(&state))
    }
  }

  private var pushRecords: PushRecords { PushRecords(keys: pushKeys, macs: pairedMacList) }

  private func reduce(_ state: inout ProjectsFeature.State, _ action: ProjectsFeature.Action) -> Effect<
    ProjectsFeature.Action
  > {
    switch action {
    case .push(let action):
      return reduce(action, &state)

    case .macsRead:
      return .run { [pushRecords] send in await send(.push(.keysRead(Result { try pushRecords.all() }))) }

    case .typing(.delegate(.actionAnswered(let id, let result))):
      guard
        let (mac, request) = state.push.changes.lazy.compactMap({ mac, change in
          if case .telling(id, let request) = change { (mac, request) } else { nil }
        }).first
      else { return .none }
      state.push.changes[mac] = nil
      if request == .forgetThisDevice { return forgetAnswered(mac, result, &state) }
      let outcome = ActionOutcome(result, lockedBecause: state.typing.problem)
      return answered(mac, request, outcome, &state)

    case .typing(.used), .typing(.typeTapped), .typing(.faceIDAnswered):
      return .send(.push(.used))

    case .typing(.surroundingsChanged):
      return state.typing.lock == .unlocked ? .none : .send(.push(.used))

    case .macPaired(let mac, _):
      if mac.push?.registersAgain == true { state.push.keys[mac.id]?.registersAgain = true }
      return .none

    case .forgetFinished(let mac, .success):
      state.push.forgetting.remove(mac)
      if let name = state.push.unconfirmed.removeValue(forKey: mac) {
        state.report(ForgetAnswer.mayStillHaveAccess(name))
      }
      state.push.keys[mac] = nil
      state.push.changes[mac] = nil
      state.push.problems[mac] = nil
      if state.push.settings == mac { state.push.settings = nil }
      return .none

    case .forgetFinished(let mac, .failure):
      state.push.forgetting.remove(mac)
      state.push.unconfirmed[mac] = nil
      return .none

    default:
      return .none
    }
  }

  private func reduce(_ action: PushAction, _ state: inout ProjectsFeature.State) -> Effect<ProjectsFeature.Action> {
    switch action {
    case .keysRead(.success(let keys)):
      state.push.isRead = true
      let known = Set(state.macs.ids)
      state.push.keys = Dictionary(keys.filter { known.contains($0.mac) }.map { ($0.mac, $0) }) { first, _ in first }
      let stale = keys.map(\.mac).filter { !known.contains($0) }
      let removing = Effect<ProjectsFeature.Action>.run { [pushRecords] _ in
        for mac in stale { try? pushRecords.remove(mac) }
      }
      return state.push.keys.isEmpty ? removing : .merge(removing, askForToken())

    case .keysRead(.failure):
      state.push.isRead = true
      return .none

    case .settingsShown(let mac):
      state.push.settings = mac
      guard mac != nil else { return .none }
      return .run { [notifications] send in await send(.push(.permissionRead(await notifications.permission()))) }

    case .permissionRead(let permission):
      state.push.permission = permission
      return .none

    case .switchChanged(_, true), .permissionAnswered, .keyMade, .tokenArrived, .tokenFailed:
      return turnOn(action, &state)

    case .switchChanged(let mac, false):
      guard state.push.changes[mac] == nil, state.push.keys[mac] != nil else { return .none }
      state.push.problems[mac] = nil
      return tell(mac, .push(.turnOff), &state)

    case .forgetConfirmed(let mac):
      guard state.push.forgetting.insert(mac).inserted else { return .none }
      state.push.changes[mac] = nil
      return tell(mac, .forgetThisDevice, &state)

    case .keyStored(_, .success):
      return .none

    case .used:
      state.push.mayTellByItself = true
      return .none

    case .keyStored(let mac, .failure):
      state.push.problems[mac] = PushSettingsContent.keychainFailed
      return .none

    case .opened(let tap):
      state.push.tap = PushState.Tap(tap: tap)
      return .none
    }
  }

  private func turnOn(_ action: PushAction, _ state: inout ProjectsFeature.State) -> Effect<ProjectsFeature.Action> {
    switch action {
    case .switchChanged(let mac, true):
      guard state.push.changes[mac] == nil, state.macs[id: mac]?.isForgotten == false else { return .none }
      state.push.problems[mac] = nil
      state.push.changes[mac] = .askingPermission
      return .run { [notifications] send in
        let isAllowed = (try? await notifications.askPermission()) ?? false
        await send(.push(.permissionAnswered(mac, isAllowed)))
      }

    case .permissionAnswered(let mac, let isAllowed):
      guard state.push.changes[mac] == .askingPermission else { return .none }
      state.push.permission = isAllowed ? .allowed : .refused
      guard isAllowed else {
        state.push.changes[mac] = nil
        state.push.problems[mac] = PushSettingsContent.refused
        return .none
      }
      state.push.changes[mac] = .makingKey
      return .merge(
        .run { [pushRecords] send in await send(.push(.keyMade(mac, Result { try pushRecords.make(for: mac) }))) },
        askForToken())

    case .keyMade(let mac, .success(let key)):
      guard state.push.changes[mac] == .makingKey else { return .none }
      state.push.keys[mac] = key
      guard let token = state.push.token else {
        state.push.changes[mac] = .waitingForToken
        return .none
      }
      return register(mac, key, token, &state)

    case .keyMade(let mac, .failure):
      guard state.push.changes[mac] == .makingKey else { return .none }
      state.push.changes[mac] = nil
      state.push.problems[mac] = PushSettingsContent.keychainFailed
      return .none

    case .tokenArrived(let token):
      state.push.token = token
      let waiting = state.push.changes.filter { $0.value == .waitingForToken }.keys
      return .merge(
        waiting.compactMap { mac in state.push.keys[mac].map { register(mac, $0, token, &state) } })

    case .tokenFailed(let reason):
      let waiting = state.push.changes.filter { $0.value == .waitingForToken }.keys
      var effects: [Effect<ProjectsFeature.Action>] = []
      for mac in waiting {
        state.push.changes[mac] = nil
        state.push.problems[mac] = PushSettingsContent.noToken(reason)
        if state.push.keys[mac]?.told == nil { effects.append(remove(mac, &state)) }
      }
      return .merge(effects)

    default:
      return .none
    }
  }

  private func askForToken() -> Effect<ProjectsFeature.Action> {
    .run { [notifications] _ in await notifications.askForToken() }
  }

  private func register(
    _ mac: PairedMac.ID, _ key: PushRecord, _ token: Data, _ state: inout ProjectsFeature.State
  ) -> Effect<ProjectsFeature.Action> {
    guard let address = key.address(token: token, environment: notifications.environment()) else {
      state.push.changes[mac] = nil
      state.push.problems[mac] = PushSettingsContent.noToken("Its token isn't valid.")
      return .none
    }
    return tell(mac, .push(.register(address)), &state)
  }

  private func tell(
    _ mac: PairedMac.ID, _ request: DeviceGateRequest, _ state: inout ProjectsFeature.State
  ) -> Effect<ProjectsFeature.Action> {
    let id = uuid()
    state.push.changes[mac] = .telling(id, request)
    return .send(.typing(.run(TypingAction(id: id, mac: mac, request: request))))
  }

  private func answered(
    _ mac: PairedMac.ID, _ request: DeviceGateRequest, _ outcome: ActionOutcome,
    _ state: inout ProjectsFeature.State
  ) -> Effect<ProjectsFeature.Action> {
    let name = state.macs[id: mac]?.shownName ?? ""
    switch (request, outcome) {
    case (.push(.register(let address)), .carriedOut):
      guard var key = state.push.keys[mac] else { return .none }
      key.told = PushTold(token: address.token, environment: address.environment)
      key.isTurningOff = false
      key.registersAgain = false
      return store(key, &state)

    case (.push(.register), .failed(let reason)), (.push(.register), .unknown(let reason)):
      state.push.tried[mac] = state.macs[id: mac]?.generation
      guard state.push.keys[mac]?.told == nil else { return .none }
      state.push.problems[mac] = PushSettingsContent.notRegistered(name, reason)
      return remove(mac, &state)

    case (.push(.turnOff), .carriedOut):
      return remove(mac, &state)

    case (.push(.turnOff), _):
      state.push.tried[mac] = state.macs[id: mac]?.generation
      guard var key = state.push.keys[mac] else { return .none }
      key.isTurningOff = true
      return store(key, &state)

    default:
      return .none
    }
  }

  /// Forget finishes on whatever the answer is. Its key for notifications goes too.
  private func forgetAnswered(
    _ mac: PairedMac.ID, _ result: Result<KageSSHOutput, any Error>, _ state: inout ProjectsFeature.State
  ) -> Effect<ProjectsFeature.Action> {
    if let connection = state.macs[id: mac], ForgetAnswer(result, of: connection) == .unconfirmed {
      state.push.unconfirmed[mac] = connection.shownName
    }
    return .concatenate(remove(mac, &state), .send(.forgetTold(mac)))
  }

  private func store(_ key: PushRecord, _ state: inout ProjectsFeature.State) -> Effect<ProjectsFeature.Action> {
    state.push.keys[key.mac] = key
    return .run { [pushRecords] send in
      await send(.push(.keyStored(key.mac, Result { try pushRecords.save(key) }.map { key })))
    }
  }

  private func remove(_ mac: PairedMac.ID, _ state: inout ProjectsFeature.State) -> Effect<ProjectsFeature.Action> {
    state.push.keys[mac] = nil
    return .run { [pushRecords] send in
      await send(.push(.keyStored(mac, Result { try pushRecords.remove(mac) }.map { nil })))
    }
  }

  /// What the app does by itself once nothing else stands in the way: open a tapped notification, and, right after
  /// a use, register again with a new token or tell a Mac that its notifications were turned off.
  private func carryOn(_ state: inout ProjectsFeature.State) -> Effect<ProjectsFeature.Action> {
    let effects = Effect.merge(openTapped(&state), showChat(&state), tellByItself(&state))
    state.push.mayTellByItself = false
    return effects
  }

  private func openTapped(_ state: inout ProjectsFeature.State) -> Effect<ProjectsFeature.Action> {
    guard var pending = state.push.tap, state.isAllowed, state.isOnScreen, state.push.isRead else { return .none }
    guard let mac = state.macs[id: pending.tap.mac], !mac.isForgotten else {
      state.push.tap = nil
      state.report(PushSettingsContent.notOpened(PushSettingsContent.macGone))
      return .none
    }
    let tabs = (mac.snapshot?.repositories ?? []).flatMap(\.worktrees).flatMap(\.tabs)
    if let tab = tabs.first(where: { UUID(uuidString: $0.id) == pending.tap.tab }) {
      state.push.tap = nil
      state.unread.isShown = false
      let open = ProjectsFeature.OpenTab(mac: mac.id, tab: tab.id)
      if tab.claudeSession != nil { state.push.chat = PushState.Chat(tab: open) }
      return .send(.tabOpened(open))
    }
    guard let asked = pending.asked else {
      pending.asked = mac.snapshotsAsked
      state.push.tap = pending
      return .none
    }
    guard mac.snapshot != nil, mac.snapshotsAnswered > asked else { return .none }
    state.push.tap = nil
    state.report(PushSettingsContent.notOpened(PushSettingsContent.tabGone(mac.shownName)))
    return .none
  }

  private func showChat(_ state: inout ProjectsFeature.State) -> Effect<ProjectsFeature.Action> {
    guard let chat = state.push.chat else { return .none }
    let wanted = chat.tab
    guard state.openTab == wanted else {
      if chat.wasOpen { state.push.chat = nil }
      return .none
    }
    state.push.chat?.wasOpen = true
    guard let mac = state.macs[id: wanted.mac], mac.viewed == .tab(wanted.tab) else { return .none }
    guard let face = mac.face else { return .none }
    state.push.chat = nil
    return face == .chat ? .none : .send(.macs(.element(id: mac.id, action: .faceChosen(.chat))))
  }

  private func tellByItself(_ state: inout ProjectsFeature.State) -> Effect<ProjectsFeature.Action> {
    let typing = state.typing
    guard state.push.mayTellByItself, state.isAllowed, state.isOnScreen, typing.lock == .unlocked,
      typing.waiting == nil,
      typing.running.isEmpty, !state.push.isTelling
    else { return .none }
    for mac in state.macs where mac.phase == .connected && !mac.isForgotten && state.push.changes[mac.id] == nil {
      guard typing.resting[mac.id] == nil, typing.served == nil || typing.served?.mac == mac.id else { continue }
      guard let key = state.push.keys[mac.id], state.push.tried[mac.id] != mac.generation else { continue }
      if key.isTurningOff {
        state.push.tried[mac.id] = mac.generation
        return tell(mac.id, .push(.turnOff), &state)
      }
      guard let token = state.push.token else { continue }
      let environment = notifications.environment()
      guard key.registersAgain || key.told != PushTold(token: token, environment: environment) else { continue }
      state.push.tried[mac.id] = mac.generation
      return register(mac.id, key, token, &state)
    }
    return .none
  }
}

/// What the notification settings of one Mac show, and the app's words about notifications.
struct PushSettingsContent: Equatable {
  static let refused =
    "Notifications are off for Kage in iOS. Allow them in the Settings app under Notifications → Kage, then turn "
    + "this on again."
  static let keychainFailed = "This device's Keychain didn't save the change. Try again."
  static let macGone = "The Mac it came from isn't paired with this device any more."

  var name: String
  var isOn: Bool
  var isChanging: Bool
  /// What a change is waiting for while it lasts.
  var progress: String?
  var explanation: String
  var note: String?

  init(_ state: ProjectsFeature.State, mac: PairedMac.ID) {
    let connection = state.macs[id: mac]
    name = connection?.shownName ?? ""
    let key = state.push.keys[mac]
    isOn = key?.told != nil && key?.isTurningOff == false
    isChanging = state.push.changes[mac] != nil
    progress =
      switch state.push.changes[mac] {
      case .none: nil
      case .askingPermission: "Waiting for iOS…"
      case .makingKey, .waitingForToken: "Waiting for Apple…"
      case .telling: "Waiting for \(name)…"
      }
    explanation = Self.explanation(name)
    note = state.push.problems[mac] ?? (key?.isTurningOff == true && !isChanging ? Self.notReached(name) : nil)
  }

  static func explanation(_ name: String) -> String {
    "When Claude on \(name) asks a question, wants a permission, finishes a turn or stops with an error, \(name) "
      + "sends a notification here. Its words are Claude's own and can name a command or a file. They are encrypted "
      + "so that only this device can read them, but iOS shows them outside Kage's Face ID, as Show Previews in the "
      + "Settings app says: When Unlocked, the default, shows them only once this device is unlocked; Always shows "
      + "them on the Lock Screen too. Tapping one opens its chat after Face ID."
  }

  static func notReached(_ name: String) -> String {
    "Kage couldn't reach \(name), so its notifications go on until Kage can tell it, or until you remove this "
      + "device on \(name), in Kage's Settings → iPhone & iPad."
  }

  static func noToken(_ reason: String) -> String { "iOS gave Kage no address for notifications. \(reason)" }

  static func notRegistered(_ name: String, _ reason: String) -> String {
    guard reason != DeviceGateRefusal.unknownAction.message else {
      return "Update Kage on \(name) to get its notifications here."
    }
    return "\(name) didn't turn on notifications: \(reason)"
  }

  static func tabGone(_ name: String) -> String { "This tab is closed on \(name)." }

  static func notOpened(_ reason: String) -> AlertState<ProjectsFeature.Action.Alert> {
    AlertState {
      TextState("Can't Open This Notification")
    } actions: {
      ButtonState(role: .cancel) { TextState("OK") }
    } message: {
      TextState(reason)
    }
  }
}

enum PushOpen {
  /// False only for the chat that is on screen while the app is open.
  static func isShownNow(_ tap: PushNotificationText.Tap?, in state: ProjectsFeature.State) -> Bool {
    guard let tap, state.isAllowed, state.isOnScreen, let open = state.openTab, open.mac == tap.mac,
      UUID(uuidString: open.tab) == tap.tab, let mac = state.macs[id: tap.mac]
    else { return true }
    return !(mac.viewed == .tab(open.tab) && mac.face == .chat)
  }
}
