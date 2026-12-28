import ComposableArchitecture
import Foundation

@testable import KageMobileKit

/// The whole app on two scripted Macs: Studio with two tabs and mini with one.
@MainActor
final class TypingPhone {
  enum Shown: Hashable, CaseIterable {
    case first
    case second
    case mini
    case list
  }

  struct Answered {
    var action: TypingAction.ID
    var result: Result<KageSSHOutput, any Error>
  }

  nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000)
  static let fiveMinutes = Duration.seconds(300)

  let biometrics = ScriptedBiometrics()
  let typing: ScriptedTyping
  let onTheirWay = RequestsOnTheirWay()
  let views: [PairedMac.ID: ScriptedMac]
  let studio: PairedMac
  let mini: PairedMac
  let clock = SplitClock()
  let macsKeychain: MemoryMacsKeychain
  let list: PairedMacList
  let push: PushBench
  let store: StoreOf<AppFeature>
  private let now = LockIsolated(TypingPhone.start)
  private let signed = LockIsolated<[BiometricPass]>([])
  private let answers = LockIsolated<[Answered]>([])
  private let actions = LockIsolated(0)

  /// A hosted phone's store is made by the app, as a view can only show one of those; it counts and answers nothing.
  /// Relaunching an earlier phone keeps what it stored: its paired-Mac list and its push keys.
  /// With `typingOver` the typing connection is that one instead of the scripted one.
  init(
    isHosted: Bool = false, push: PushBench = PushBench(), relaunching earlier: TypingPhone? = nil,
    typingOver connect: (@Sendable () async throws -> MacLink)? = nil, ends: LateEnds? = nil
  ) throws {
    let push = earlier?.push ?? push
    self.push = push
    let macsKeychain = earlier?.macsKeychain ?? MemoryMacsKeychain()
    self.macsKeychain = macsKeychain
    let list = earlier?.list ?? PairedMacList(keychain: macsKeychain.client, service: "test")
    let (studio, mini) =
      if let earlier { (earlier.studio, earlier.mini) } else {
        (try list.add(.studio()), try list.add(.studio("mini")))
      }
    let views = [studio.id: ScriptedMac(), mini.id: ScriptedMac()]
    let typing = ScriptedTyping(ScriptedMac.deviceKeys)
    (self.list, self.studio, self.mini, self.views, self.typing) = (list, studio, mini, views, typing)
    let prepare: (inout DependencyValues) -> Void = { [biometrics, clock, now, signed, push, onTheirWay] in
      $0.biometrics = biometrics.client
      $0.continuousClock = clock
      $0.alertClock = clock.alerts
      $0.date = DateGenerator { now.value }
      $0.uuid = .incrementing
      $0.pairedMacList = list
      $0.deviceKeys = DeviceKeysClient(
        keys: { ScriptedMac.deviceKeys }, freshKeys: { ScriptedMac.deviceKeys },
        unlocked: { pass in
          signed.withValue { $0.append(pass) }
          return ScriptedMac.deviceKeys
        })
      $0.macLink = MacLinkClient(open: { endpoint, key in
        guard key.publicKey == ScriptedMac.deviceKeys.view.signingKey.publicKey else {
          if let connect { return try await connect() }
          return onTheirWay.watching(try await typing.open(endpoint, key))
        }
        let mac = endpoint == studio.endpoint ? studio : mini
        guard let view = views[mac.id] else { throw KageSSHError.unreachable }
        return try await view.clientWithoutKeys.open(endpoint, key)
      })
      $0.macConnection = MacConnectionClient(
        run: { _, _, _, _ in try await Task.never() }, authenticate: { _, _, _ in try await Task.never() })
      $0.terminalScreens = RecordedScreens().clientThatEncodes
      $0.pushKeys = push.keys
      $0.pushNotifications = push.client
    }
    let deviceName = "Contract iPhone"
    guard !isHosted else {
      store = AppFeature.store(deviceName: deviceName, withDependencies: prepare)
      return
    }
    store = Store(initialState: AppFeature.State(deviceName: deviceName)) { [actions, answers] in
      Reduce { _, action in
        actions.withValue { $0 += 1 }
        if case .projects(.typing(.delegate(.actionAnswered(let id, let result)))) = action {
          answers.withValue { $0.append(Answered(action: id, result: result)) }
        }
        return .none
      }
      AppWithLateEnds(ends: ends)
    } withDependencies: {
      prepare(&$0)
    }
  }

  nonisolated deinit {}

  var state: AppFeature.State { store.withState { $0 } }
  var pushRecords: PushRecords { PushRecords(keys: push.keys, macs: list) }
  var typingState: TypingLockFeature.State { state.projects.typing }
  var content: TypingContent { TypingContent(typingState) }
  var answered: [Answered] { answers.value }
  var passesUsed: [BiometricPass] { signed.value }
  var problems: [String] { views.values.flatMap(\.problems) + typing.problems + biometrics.problems }

  /// Everything about the app but why the last text wasn't typed, and how much it asked of others.
  struct AllButTheWords: Equatable {
    var state: AppFeature.State
    var calls: Int
    var asked: Int
  }

  var allButTheWords: AllButTheWords {
    var state = state
    state.projects.typing.inputProblem = nil
    return AllButTheWords(state: state, calls: typing.calls, asked: biometrics.asked)
  }

  func view(_ mac: PairedMac) -> ScriptedMac { views[mac.id] ?? ScriptedMac() }

  func settle() async {
    await Settled.after { views.values.reduce(actions.value + typing.calls + biometrics.asked) { $0 + $1.calls } }
  }

  func send(_ action: AppFeature.Action) async {
    store.send(action)
    await settle()
  }

  func type(_ action: TypingLockFeature.Action) async { await send(.projects(.typing(action))) }

  var controls: TypingActions {
    store.scope(state: \.projects.typing, action: \.projects.typing)
      .typingActions(for: typingState.surroundings.shown)
  }

  /// Opens the photo picker on the session on screen and chooses in it.
  func choosePhotos(_ photos: [ChosenImage]) async { await after { controls.pickPhotos()(photos) } }

  func press(_ text: String) async { await type(made(.paste(text, pressesReturn: false))) }

  func made(
    _ input: TypingInput, for session: TypingLockFeature.Target? = nil, isRepeat: Bool = false
  ) -> TypingLockFeature.Action {
    .inputMade(
      TypingLockFeature.Made(
        input: input, session: session ?? typingState.surroundings.shown, turn: typingState.turn, isRepeat: isRepeat))
  }

  /// A key that is still held writes once more.
  func holdOn(_ text: String) async { await type(made(.paste(text, pressesReturn: false), isRepeat: true)) }

  func after(_ step: () -> Void) async {
    step()
    await settle()
  }

  /// Opens the app and connects to both Macs, which list their tabs.
  func arrive() async {
    await send(.scenePhaseChanged(.active))
    await after { biometrics.succeed() }
    await connectViews()
  }

  func connectViews(to macs: [PairedMac]? = nil) async {
    for mac in macs ?? [studio, mini] where view(mac).stage == .opening {
      await after { view(mac).accept() }
      await after { view(mac).answer(.success(snapshot(of: mac).answer)) }
    }
  }

  func snapshot(of mac: PairedMac) -> MacSnapshot { mac == studio ? .studio() : .mini() }

  func show(_ shown: Shown, live: Bool = true) async {
    await send(.projects(.tabOpened(tab(shown))))
    if live, shown != .list { await after { view(mac(shown)).send(.screen("question")) } }
  }

  func tab(_ shown: Shown) -> ProjectsFeature.OpenTab? {
    switch shown {
    case .first: ProjectsFeature.OpenTab(mac: studio.id, tab: MacSnapshot.firstTab)
    case .second: ProjectsFeature.OpenTab(mac: studio.id, tab: MacSnapshot.secondTab)
    case .mini: ProjectsFeature.OpenTab(mac: mini.id, tab: MacSnapshot.miniTab)
    case .list: nil
    }
  }

  func mac(_ shown: Shown) -> PairedMac { shown == .mini ? mini : studio }

  func target(_ shown: Shown) -> TypingLockFeature.Target {
    TypingLockFeature.Target(mac: mac(shown).id, session: session(shown))
  }

  func session(_ shown: Shown) -> String { tab(shown).map { MacSnapshot.session($0.tab) } ?? "" }

  /// Lets the Mac open the session on screen for typing, after a Face ID of its own when typing is locked.
  func unlock() async {
    if typingState.lock != .unlocked { await giveTypingItsOwnFaceID() }
    await openTyping()
  }

  func giveTypingItsOwnFaceID() async {
    await type(.typeTapped)
    await after { biometrics.succeed() }
  }

  /// Opens the app with the first tab on screen, ready to be typed into.
  func arriveReady(on shown: Shown = .first) async {
    await arrive()
    await show(shown)
    await openTyping()
  }

  func openTyping() async {
    await after { typing.accept() }
    await after { typing.openAttach() }
  }

  static let replacedSession = "supa-3e9f6b3b-85e8-4e85-8b8a-3b909d5ecd44"

  /// The Mac runs the first tab in another session now.
  func replaceFirstSession() async {
    var snapshot = MacSnapshot.studio()
    snapshot.repositories[0].worktrees[0].tabs[0].session = Self.replacedSession
    let view = view(studio)
    await waitForConnections(.seconds(10))
    await after { view.answer(.success(snapshot.answer)) }
    await after { typing.openAttach() }
    await after { view.send(.ended) }
    await waitForConnections(.seconds(10))
    await after { view.answer(.success(snapshot.answer)) }
    await after { view.send(.screen("new session")) }
  }

  /// Time passes for typing; the view connections stay as they are.
  func wait(_ duration: Duration) async {
    suspend(for: duration)
    await clock.typing.advance(by: duration)
    await settle()
  }

  /// Time passes, but nothing in the app runs.
  func suspend(for duration: Duration) {
    now.withValue {
      $0 += TimeInterval(duration.components.seconds) + TimeInterval(duration.components.attoseconds) / 1e18
    }
  }

  /// Time passes for the pause between one alert and the next, and for nothing else.
  func waitForAlerts(_ pause: Duration = AlertQueue.screenGap) async {
    await clock.alerts.advance(by: pause)
    await settle()
  }

  func waitForConnections(_ duration: Duration) async {
    await clock.connections.advance(by: duration)
    await settle()
  }
}

extension MacSnapshot {
  static let miniTab = "2D8E5A2A-74D7-4D74-9A79-2A8F8C4DBC33"

  static func mini(tab: String = miniTab) -> MacSnapshot {
    MacSnapshot(
      machineName: "mini",
      repositories: [
        Project(
          id: "/site", name: "site",
          worktrees: [
            Worktree(
              id: "/site", name: "main", branch: "main",
              tabs: [Tab(id: tab, title: "codex", session: session(tab), isSessionRunning: true)])
          ])
      ])
  }
}

extension RecordedScreens {
  /// Encodes a paste as its text, so a test reads what was written.
  var clientThatEncodes: TerminalScreensClient {
    var client = client
    client.bytes = { _, input in
      switch input {
      case .paste(let text, let pressesReturn): Data((pressesReturn ? text + "\r" : text).utf8)
      case .key(let key): Data(key.written.utf8)
      }
    }
    return client
  }
}

extension TerminalKey {
  fileprivate var written: String {
    switch code {
    case .character(let character): String(character)
    case .text(let text): text
    default: "<\(code)>"
    }
  }
}
