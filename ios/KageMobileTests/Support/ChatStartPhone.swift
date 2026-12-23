import Foundation

@testable import KageMobileKit

/// The whole app with New Conversation of one folder on Studio on screen.
@MainActor
struct ChatStartPhone {
  nonisolated static let feature = "/app-feature"
  nonisolated static let folder = "folder:/notes"

  let phone: TypingPhone
  let place: MacWorktree

  init(in worktree: String = folder, isHosted: Bool = false) throws {
    phone = try TypingPhone(isHosted: isHosted)
    place = MacWorktree(mac: phone.studio.id, worktree: worktree)
  }

  /// The box for the folder's first message is open.
  static func arrived(in worktree: String = folder, on snapshot: MacSnapshot = .thatStartsClaude()) async throws
    -> ChatStartPhone
  {
    let start = try ChatStartPhone(in: worktree)
    await start.phone.arrive(studio: snapshot)
    await start.send(.newTapped(start.place))
    return start
  }

  /// The Mac opened the tab for the text, and the tab's chat is on screen with nothing in front of its box.
  static func waiting(_ text: String = "hello") async throws -> ChatStartPhone {
    let start = try await arrived()
    await start.say(text)
    await start.answer(.open)
    await start.cover(false)
    return start
  }

  var state: ProjectsFeature.State { phone.state.projects }
  var typing: ScriptedTyping { phone.typing }
  var mac: ScriptedMac { phone.view(phone.studio) }
  var start: ChatStartState.Start? { state.chatStart.starts[place] }
  var content: ChatStartContent? { ChatStartContent(state, place) }
  var isBoxOpen: Bool { state.chatStart.shown == place }
  var asked: [DeviceGateRequest] {
    phone.requests.filter { if case .startClaude = $0 { true } else { false } }
  }
  /// The ids of the tabs the Mac was asked for.
  var tabs: [String] {
    asked.compactMap { if case .startClaude(_, let tab, _) = $0 { tab.uuidString } else { nil } }
  }
  /// The tab that was asked for last.
  var tab: ProjectsFeature.OpenTab { ProjectsFeature.OpenTab(mac: phone.studio.id, tab: tabs.last ?? "none") }
  var draft: String { state.drafts[tab] ?? "" }
  var notice: String? { state.chatSend.notices[tab]?.text }
  var offersTerminal: Bool { state.chatSend.notices[tab]?.offersTerminal ?? false }
  var said: [String] { typing.said.map(\.message.text) }
  var chat: ChatContent? { state.macs[id: phone.studio.id].map { ChatContent($0) } }
  var chatState: ChatFeature.State? { state.macs[id: phone.studio.id]?.chat }
  /// What the chat shows above the box.
  var above: ChatContent? { state.macs[id: tab.mac].map { ChatContent($0, in: state, tab) } }
  /// Every text on screen that says why Claude isn't ready.
  var reasonsShown: [String] {
    var texts = [notice, above?.status?.text].compactMap(\.self)
    if case .starting(let reason?) = above?.place { texts.append(reason) }
    return texts.flatMap { text in Self.reasons.filter { text.contains($0) } }
  }
  /// How often Open Terminal is on screen.
  var waysToTheTerminal: Int {
    guard let above else { return 0 }
    var ways = [offersTerminal, above.status?.offersTerminal == true]
    if case .starting = above.place { ways.append(above.offersTerminalAtStart) }
    return ways.count(where: \.self)
  }
  private static let reasons = ChatStartRefusedTests.reasons.compactMap(\.1)

  var isOnScreen: Bool { state.openTab == tab && state.macs[id: tab.mac]?.face(of: tab.tab) == .chat }

  func send(_ action: ChatStartAction) async { await phone.send(.projects(.chatStart(action))) }

  func write(_ text: String) async { await send(.textChanged(place, text)) }

  /// Writes the first message and taps Send, over a typing connection that opens when it has to.
  func say(_ text: String) async {
    await write(text)
    await tapSend()
  }

  func tapSend() async {
    await send(.sendTapped(place))
    await acceptTyping()
  }

  func acceptTyping() async {
    if typing.connection?.stage == .opening { await phone.after { typing.accept() } }
  }

  /// Kage says what became of the tab.
  func answer(_ phase: DeviceClaudeTab.Phase) async {
    await answer(.success(KageSSHOutput(exitStatus: 0, output: Data("{\"tab\":\"\(phase.rawValue)\"}\n".utf8))))
  }

  func answer(_ result: Result<KageSSHOutput, any Error>) async { await phone.after { typing.answerRun(result) } }

  func answerSaying(_ outcome: DeviceSayOutcome) async {
    guard let id = typing.said.last?.message.id, let line = try? DeviceSayWire.line(.answered(id: id, outcome: outcome))
    else { return }
    await answer(.success(KageSSHOutput(exitStatus: 0, output: line.dropLast())))
  }

  func frame(_ frame: DeviceChatFrame) async { await phone.after { mac.sendChat(frame) } }

  /// Claude is idle and nobody has written to it.
  func isReady(_ conversation: String = "new") async { await frame(.opened(ChatPages.empty(conversation))) }

  func cover(_ isCovered: Bool) async { await send(.coverChanged(tab, isCovered)) }

  func open(_ tab: ProjectsFeature.OpenTab?) async { await phone.send(.projects(.tabOpened(tab))) }

  /// The view connection stops until the person tries again, and typing lets its connection to the Mac go with it.
  func reconnectsWithoutTyping() async {
    await phone.after { mac.end() }
    await phone.waitForConnections(.seconds(1))
    await phone.after { mac.refuse(KageSSHError.notAccepted) }
    await phone.after { typing.end() }
    await phone.send(.projects(.macs(.element(id: tab.mac, action: .tryAgainTapped))))
    await phone.after { mac.accept() }
    await phone.after { mac.answer(.success(listing().answer)) }
  }

  /// The next snapshots have the tab, as a shell or with a Claude that reports itself.
  func isListed(reporting: Bool = false, running: Bool = true) async {
    await phone.refresh(studio: listing(reporting: reporting, running: running))
  }

  func listing(reporting: Bool = false, running: Bool = true) -> MacSnapshot {
    MacSnapshot.thatStartsClaude().listing(tab.tab, in: place.worktree, reporting: reporting, running: running)
  }

  func isGone() async { await phone.refresh(studio: .thatStartsClaude()) }

  /// Time passes while the Macs go on answering.
  func passes(_ seconds: Int, listed: Bool = true) async {
    for _ in 0..<seconds / 5 {
      await phone.waitForConnections(.seconds(5))
      for mac in [phone.studio, phone.mini] where phone.view(mac).asksInFlight > 0 {
        let snapshot = mac == phone.studio ? (listed ? listing() : .thatStartsClaude()) : .mini()
        await phone.after { phone.view(mac).answer(.success(snapshot.answer)) }
      }
    }
  }
}

extension MacSnapshot {
  /// Studio with a project of two worktrees, one of them without a tab, and a folder, on a Kage that starts Claude for
  /// a device.
  static func thatStartsClaude() -> MacSnapshot {
    var snapshot = MacSnapshot.studio().with(accounts: [work, personal])
      .adding(worktree: ChatStartPhone.feature, name: "feature")
    snapshot.repositories.append(
      Project(
        id: ChatStartPhone.folder, name: "notes",
        worktrees: [Worktree(id: ChatStartPhone.folder, name: "notes", branch: nil, tabs: [])]))
    for project in snapshot.repositories.indices {
      for worktree in snapshot.repositories[project].worktrees.indices {
        let isFolder = snapshot.repositories[project].worktrees[worktree].id == ChatStartPhone.folder
        snapshot.repositories[project].worktrees[worktree].newTabClaudeAccountID = isFolder ? personal.id : work.id
      }
    }
    return snapshot
  }

  func listing(_ tab: Tab.ID, in worktree: Worktree.ID, reporting: Bool, running: Bool) -> MacSnapshot {
    var snapshot = self
    for project in snapshot.repositories.indices {
      for index in snapshot.repositories[project].worktrees.indices
      where snapshot.repositories[project].worktrees[index].id == worktree {
        snapshot.repositories[project].worktrees[index].tabs.append(
          Tab(
            id: tab, title: "claude", session: MacSnapshot.session(tab), isSessionRunning: running,
            agents: reporting ? [Agent(kind: "claude", activity: .idle)] : []))
      }
    }
    return snapshot
  }

  func starting(as account: ClaudeAccount.ID?) -> MacSnapshot {
    var snapshot = self
    for project in snapshot.repositories.indices {
      for worktree in snapshot.repositories[project].worktrees.indices {
        snapshot.repositories[project].worktrees[worktree].newTabClaudeAccountID = account
      }
    }
    return snapshot
  }
}
