import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ProjectsFeatureTests {
  private static let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")

  private static let snapshotJSON = #"""
    {"schemaVersion": 1, "kageVersion": "9", "machineName": "Studio", "somethingNew": {"a": 1}, "workspaces": [],
     "repositories": [
      {"id": "/app", "name": "app", "rootPath": "/app", "isGitRepository": true, "worktrees": [
        {"id": "/app", "name": "main", "branch": "main", "path": "/app", "isMain": true, "isPinned": false, "tabs": [
          {"id": "T1", "title": "claude", "isFocused": true, "surfaceID": "S1", "zmxSession": "supa-1",
           "isSessionRunning": true, "agents": [
             {"kind": "claude", "activity": "awaitingInput"}, {"kind": "codex", "activity": "busy"}]},
          {"id": "T2", "title": "zsh", "isFocused": false, "surfaceID": "S2", "isSessionRunning": false, "agents": [
             {"kind": "someday", "activity": "dreaming"}, {"kind": "pi", "activity": "idle"},
             {"kind": "kimi", "activity": "error"}, {"kind": "grok", "activity": "compacting"}]},
          {"id": "T3", "title": "review", "isFocused": false, "surfaceID": "S3", "isSessionRunning": false, "agents": [
             {"kind": "codex", "activity": "busy"}, {"kind": "claude", "activity": "awaitingInput"}]}]},
        {"id": "/app-login", "name": "Login page", "branch": "login", "path": "/app-login", "isMain": false,
         "isPinned": true, "tabs": []}]},
      {"id": "folder:/notes", "name": "notes", "rootPath": "/notes", "isGitRepository": false, "worktrees": []}]}
    """#

  @Test
  func everyMacShowsItsProjectsWorktreesAndTabsWithTheirAgentsAndWhoWaitsForInput() async throws {
    let studio = PairedMac.studio("Studio")
    let mini = PairedMac.studio("mini")
    let phone = PhoneWithMacs([studio, mini], list: Self.list)
    await phone.send(.onScreenChanged(true))
    #expect(ProjectsContent(phone.state.shownMacs).macs.map(\.status?.text) == ["Connecting…", "Connecting…"])
    await phone.connect(studio, answering: try MacSnapshot.decode(Data(Self.snapshotJSON.utf8)))
    await phone.connect(mini, answering: MacSnapshot(machineName: "Mac mini", repositories: []))

    let macs = ProjectsContent(phone.state.shownMacs).macs
    #expect(macs.map(\.name) == ["Studio", "Mac mini"])
    #expect(macs.map(\.status) == [nil, nil])
    #expect(macs[1].list == .empty("No projects on this Mac yet."))
    guard case .projects(let projects) = macs[0].list else {
      Issue.record("no projects: \(macs[0].list)")
      return
    }
    #expect(projects.map(\.name) == ["app", "notes"])
    #expect(projects[0].worktrees.map(\.name) == ["main", "Login page"])
    #expect(projects[0].worktrees.map(\.branch) == [nil, "login"])
    let tabs = projects[0].worktrees[0].tabs
    #expect(tabs.map(\.title) == ["claude", "zsh", "review"])
    #expect(tabs.map(\.isAwaitingInput) == [true, false, true])
    #expect(tabs[0].agents == "Claude Code: waiting for you, Codex: working")
    #expect(tabs[1].agents == "someday, Pi: idle, Kimi Code: stopped with an error, Grok Code: compacting")
  }

  @Test
  func aSnapshotFromAnOlderKageWithoutTheOptionalFieldsStillShows() throws {
    let older = try MacSnapshot.decode(
      Data(
        #"""
        {"schemaVersion": 1, "kageVersion": "1", "machineName": "Old", "workspaces": [], "repositories": [
          {"id": "/a", "name": "app", "rootPath": "/a", "isGitRepository": true, "worktrees": [
            {"id": "/a", "name": "main", "path": "/a", "isMain": true, "isPinned": false, "tabs": [
              {"id": "T1", "title": "zsh", "isFocused": true, "surfaceID": "S1", "agents": []},
              {"id": "T2", "title": "claude", "isFocused": false, "surfaceID": "S2", "zmxSession": "supa-2",
               "agents": [{"kind": "claude", "activity": "idle"}]}]}]}]}
        """#.utf8))
    var mac = MacConnectionFeature.State(mac: .studio("Old"), snapshot: older, viewed: .tab("T2"))
    mac.phase = .connected
    guard case .projects(let projects) = MacContent(mac).list else {
      Issue.record("no projects")
      return
    }
    #expect(projects[0].worktrees[0].branch == nil)
    #expect(projects[0].worktrees[0].tabs.map(\.agents) == [nil, "Claude Code: idle"])
    #expect(mac.viewedTab?.runningSession == "supa-2", "an older Kage doesn't say whether a session runs")
  }

  @Test
  func openingATabWatchesItOnItsMacAndGoingBackStops() async {
    let studio = PairedMac.studio("Studio")
    let mini = PairedMac.studio("mini")
    let phone = PhoneWithMacs([studio, mini], list: Self.list)
    await phone.send(.onScreenChanged(true))
    await phone.connect(studio, answering: .studio())
    await phone.connect(mini, answering: .studio(name: "mini"))

    await phone.send(.tabOpened(.init(mac: studio.id, tab: MacSnapshot.firstTab)))
    #expect(phone.macs[studio.id]?.channels.map(\.session) == [MacSnapshot.session(MacSnapshot.firstTab)])
    #expect(phone.macs[mini.id]?.channels.isEmpty == true)
    await phone.theMac(studio) { $0.send(.screen("one")) }
    #expect(phone.screens.shown(on: studio.id) == [.screen("one")])

    await phone.send(.tabOpened(.init(mac: mini.id, tab: MacSnapshot.secondTab)))
    #expect(phone.macs[studio.id]?.channels.isEmpty == true)
    #expect(phone.screens.shown(on: studio.id).isEmpty)
    #expect(phone.macs[mini.id]?.channels.map(\.session) == [MacSnapshot.session(MacSnapshot.secondTab)])

    await phone.send(.tabOpened(nil))
    #expect(phone.macs[mini.id]?.channels.isEmpty == true)
    #expect(phone.state.macs.map(\.viewed) == [.projects, .projects])
  }

  @Test
  func oneMacsTroubleLeavesTheOthersConnectionAlone() async {
    let studio = PairedMac.studio("Studio")
    let mini = PairedMac.studio("mini")
    let phone = PhoneWithMacs([studio, mini], list: Self.list)
    await phone.send(.onScreenChanged(true))
    await phone.connect(studio, answering: .studio())
    await phone.connect(mini, answering: .studio(name: "mini"))
    await phone.theMac(mini) { $0.end() }
    #expect(phone.state.macs.map(\.phase) == [.connected, .waiting])
    #expect(phone.macs[studio.id]?.isToldToClose == false)
    await phone.wait(.seconds(5))
    #expect(phone.macs[studio.id]?.asked == 2)
    #expect(phone.macs[mini.id]?.attempts == 2)

    await phone.send(.onScreenChanged(false))
    #expect(phone.macs[studio.id]?.isToldToClose == true)
    #expect(phone.macs[mini.id]?.isToldToClose == true)
  }

  @Test
  func aMacPairedWhileOthersAreListedConnectsAtOnceAndShowsWhatItAnsweredWhilePairing() async {
    let studio = PairedMac.studio("Studio")
    let phone = PhoneWithMacs([studio], list: Self.list)
    await phone.send(.onScreenChanged(true))
    let mini = PairedMac.studio("mini")
    await phone.send(.macPaired(mini, .studio(name: "mini")))
    #expect(phone.state.macs.ids == [studio.id, mini.id])
    #expect(phone.state.macs[id: mini.id]?.snapshot == .studio(name: "mini"))
    #expect(phone.state.macs[id: mini.id]?.phase != .idle)
  }

  @Test
  func aMacReadOrPairedWhileConnectingIsForbiddenWaitsUntilItIsAllowed() async {
    let studio = PairedMac.studio("Studio")
    let mini = PairedMac.studio("mini")
    let phone = PhoneWithMacs([studio, mini], listed: [], list: Self.list)
    await phone.send(.allowedChanged(false))
    await phone.send(.onScreenChanged(true))
    await phone.send(.macsRead([studio]))
    #expect(phone.state.macs.ids == [studio.id])
    #expect(phone.macs[studio.id]?.attempts == 0, "a Mac read from the list connects while that is forbidden")
    await phone.send(.macPaired(mini, .studio(name: "mini")))
    #expect(phone.state.macs.ids == [studio.id, mini.id])
    #expect(phone.macs[mini.id]?.attempts == 0, "a Mac just paired connects while that is forbidden")
    await phone.send(.allowedChanged(true))
    #expect(phone.macs[studio.id]?.attempts == 1)
    #expect(phone.macs[mini.id]?.attempts == 1)
  }

  @Test
  func aForgetTheKeychainRefusesKeepsTheMacAndSaysSo() async throws {
    let keychain = MemoryMacsKeychain()
    let list = PairedMacList(keychain: keychain.client, service: "test")
    let mac = try list.add(.studio())
    let phone = PhoneWithMacs([mac], list: list)
    await phone.send(.onScreenChanged(true))
    keychain.fail(with: .keychain(errSecInteractionNotAllowed))
    await phone.send(.forgetTapped(mac.id))
    #expect(phone.state.alert != nil)
    await phone.send(.alert(.presented(.forgetConfirmed(mac.id))))
    #expect(phone.state.shownMacs.map(\.id) == [mac.id])
    await phone.clock.advance(by: AlertQueue.gap)
    await phone.settle()
    #expect(phone.state.alert?.title == TextState("Couldn't Forget Studio"))
    #expect(phone.macs[mac.id]?.isToldToClose == false)
  }

  @Test
  func forgettingTheMacWhoseTabIsOpenClosesTheTab() async throws {
    let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    let mac = try list.add(.studio())
    let phone = PhoneWithMacs([mac], list: list)
    await phone.send(.onScreenChanged(true))
    await phone.connect(mac, answering: .studio())
    await phone.send(.tabOpened(.init(mac: mac.id, tab: MacSnapshot.firstTab)))
    await phone.theMac(mac) { $0.send(.screen("one")) }
    await phone.send(.forgetTapped(mac.id))
    await phone.send(.alert(.presented(.forgetConfirmed(mac.id))))
    #expect(phone.state.openTab == nil)
    #expect(phone.screens.shown(on: mac.id).isEmpty)
  }
}
