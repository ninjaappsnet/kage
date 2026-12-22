import ComposableArchitecture
import Foundation

@testable import KageMobileKit

extension MacSnapshot {
  static let newTabID = "3E9F6B3A-85E8-4E85-9B79-3B9F9D5ECD44"

  static let work = ClaudeAccount(id: "work", name: "Work", isDefault: true)
  static let personal = ClaudeAccount(id: "personal", name: "Personal")

  func with(accounts: [ClaudeAccount]) -> MacSnapshot {
    var snapshot = self
    snapshot.claudeAccounts = accounts
    return snapshot
  }

  func adding(tab id: String, title: String = "zsh", isRunning: Bool = true) -> MacSnapshot {
    var snapshot = self
    snapshot.repositories[0].worktrees[0].tabs.append(
      Tab(id: id, title: title, session: MacSnapshot.session(id), isSessionRunning: isRunning))
    return snapshot
  }

  func adding(worktree id: String, name: String) -> MacSnapshot {
    var snapshot = self
    snapshot.repositories[0].worktrees.append(MacSnapshot.Worktree(id: id, name: name, branch: name, tabs: []))
    return snapshot
  }

  func removing(tab id: String) -> MacSnapshot {
    var snapshot = self
    snapshot.repositories[0].worktrees[0].tabs.removeAll { $0.id == id }
    return snapshot
  }

  func setting(tab id: String, running isRunning: Bool?) -> MacSnapshot {
    var snapshot = self
    if let index = snapshot.repositories[0].worktrees[0].tabs.firstIndex(where: { $0.id == id }) {
      snapshot.repositories[0].worktrees[0].tabs[index].isSessionRunning = isRunning
    }
    return snapshot
  }

}

extension KageSSHOutput {
  static let carriedOut = KageSSHOutput(exitStatus: 0, output: Data())

  static func failed(_ reason: String, status: Int = 1) -> KageSSHOutput {
    KageSSHOutput(exitStatus: status, output: Data(), errors: Data("Error: \(reason)\n".utf8))
  }
}

extension TypingPhone {
  nonisolated static let worktree = "/app"

  var firstTab: ProjectsFeature.OpenTab { ProjectsFeature.OpenTab(mac: studio.id, tab: MacSnapshot.firstTab) }

  var requests: [DeviceGateRequest] { typing.requests }

  /// Forgets the Mac, and the Mac removes this device.
  func forget(_ mac: PairedMac? = nil) async {
    let mac = mac ?? studio
    await send(.projects(.forgetTapped(mac.id)))
    await waitForAlerts()
    await send(.projects(.alert(.presented(.forgetConfirmed(mac.id)))))
    if biometrics.isAsking { await after { biometrics.succeed() } }
    if typing.connection?.stage == .opening { await after { typing.accept() } }
    guard requests.last == .forgetThisDevice, typing.runsInFlight > 0 else { return }
    await after { typing.answerRun(.success(.carriedOut), at: typing.runsInFlight - 1) }
  }

  var alert: AlertState<ProjectsFeature.Action.Alert>? { state.projects.alert }

  var alertTitle: String? { alert.map { String(state: $0.title) } }

  var alertMessage: String? { alert?.message.map { String(state: $0) } }

  func tapNewTab(_ kind: NewTabKind, on mac: PairedMac? = nil) async {
    let mac = mac ?? studio
    await send(.projects(.tabs(.newTapped(mac.id, worktree: mac == studio ? Self.worktree : "/site", kind))))
  }

  func tap(_ action: TabsAction) async { await send(.projects(.tabs(action))) }

  func confirmClose(_ tab: ProjectsFeature.OpenTab) async {
    await send(.projects(.alert(.presented(.closeTabConfirmed(tab)))))
  }

  /// Answers the question the way a person does: waits until it is the one on screen, then taps Close Tab.
  func answerQuestion(toClose tab: ProjectsFeature.OpenTab) async {
    for _ in 0..<6 where alert?.buttons.contains(where: { $0.action.action == .closeTabConfirmed(tab) }) != true {
      await dismissAlert()
      await waitForAlerts()
    }
    await confirmClose(tab)
  }

  func dismissAlert() async {
    guard alert != nil else { return }
    await send(.projects(.alert(.dismiss)))
  }

  /// Opens the app, and connects to both Macs, of which the first lists the given snapshot.
  func arrive(studio snapshot: MacSnapshot) async {
    await send(.scenePhaseChanged(.active))
    await after { biometrics.succeed() }
    await after { view(studio).accept() }
    await after { view(studio).answer(.success(snapshot.answer)) }
    await connectViews(to: [mini])
  }

  func viewReturns(studio snapshot: MacSnapshot) async {
    if view(studio).stage == .open, view(studio).isToldToClose { await after { view(studio).end() } }
    for _ in 0..<6 where view(studio).stage == nil { await waitForConnections(.seconds(5)) }
    await after { view(studio).accept() }
    await after { view(studio).answer(.success(snapshot.answer)) }
  }

  /// The next snapshots the Macs are asked for are these.
  func refresh(studio snapshot: MacSnapshot) async {
    for _ in 0..<3 where view(studio).asksInFlight == 0 { await waitForConnections(.seconds(5)) }
    for mac in [studio, mini] where view(mac).asksInFlight > 0 {
      let answer = mac == studio ? snapshot.answer : self.snapshot(of: mac).answer
      await after { view(mac).answer(.success(answer)) }
    }
  }

  func listsTabs(of mac: PairedMac? = nil) -> [String] {
    let content = ProjectsContent(state.projects.shownMacs)
    return content.macs.first { $0.id == (mac ?? studio).id }.map { mac in
      guard case .projects(let projects) = mac.list else { return [] }
      return projects.flatMap(\.worktrees).flatMap(\.tabs).map(\.title)
    } ?? []
  }

  func startContent(_ tab: ProjectsFeature.OpenTab? = nil) -> TabStartContent? {
    let tab = tab ?? firstTab
    guard let mac = state.projects.macs[id: tab.mac] else { return nil }
    return TabStartContent(mac, state.projects.tabs, tab: tab.tab)
  }
}
