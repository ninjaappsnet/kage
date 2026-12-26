import Foundation
import Testing

@testable import KageMobileKit

/// What the first screen shows of a Mac it isn't connected to, or can't read.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct SessionListMacsTests {
  private static let list = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
  private static let studio = MacSnapshot.made([
    .made("app", [.made("main", [.made("ask", .awaitingInput), .made("build", .busy)])])
  ])

  @MainActor
  private struct Bench {
    let mac = PairedMac.studio("Studio")
    let phone: PhoneWithMacs
    var list: SessionListContent { SessionListContent(phone.state) }
    var shown: MacSessions? { list.macs.first }
    var showsRows: Bool { list.needing == ["ask"] && list.listed == ["Studio/app: build"] }
    var hasNoRows: Bool { list.needing == [] && list.listed == [] }

    init(connected: Bool = true) async {
      phone = PhoneWithMacs([mac], list: SessionListMacsTests.list)
      await phone.send(.onScreenChanged(true))
      if connected { await phone.connect(mac, answering: SessionListMacsTests.studio) }
    }

    func drop() async { await phone.theMac(mac) { $0.end() } }
    func refuse(_ error: KageSSHError = .unreachable) async { await phone.theMac(mac) { $0.refuse(error) } }
    func comesBack() async { await phone.connect(mac, answering: SessionListMacsTests.studio) }
  }

  @Test
  func aMacNeverReachedHasItsHeadingAndStatusAndNoRows() async {
    let bench = await Bench(connected: false)
    #expect(bench.hasNoRows)
    #expect(bench.shown?.name == "Studio")
    #expect(bench.shown?.status?.text == "Connecting…")
    #expect(bench.shown?.notice == nil)
    await bench.refuse()
    #expect(bench.hasNoRows)
    #expect(bench.shown?.status?.text.contains("Trying again…") == true)
  }

  @Test
  func aDropAndAFirstAttemptThatSucceedsMovesNothing() async {
    let bench = await Bench()
    #expect(bench.showsRows)
    await bench.drop()
    #expect(bench.phone.state.macs.first?.phase == .waiting)
    #expect(bench.showsRows, "gone with the connection")
    await bench.phone.wait(.seconds(1))
    #expect(bench.phone.state.macs.first?.phase == .connecting)
    #expect(bench.showsRows)
    await bench.comesBack()
    #expect(bench.showsRows)
    #expect(bench.shown?.status == nil)
  }

  @Test
  func aFirstAttemptThatFailsRemovesTheRowsUntilTheNextSnapshot() async {
    let bench = await Bench()
    await bench.drop()
    await bench.phone.wait(.seconds(1))
    await bench.refuse()
    #expect(bench.hasNoRows)
    #expect(bench.shown?.status?.text.contains("Trying again…") == true, "nothing says why")
    await bench.phone.wait(.seconds(2))
    #expect(bench.hasNoRows)
    await bench.comesBack()
    #expect(bench.showsRows)
  }

  @Test
  func aSecondDropWithinTheMinuteRemovesTheRowsAtOnceAndALaterOneDoesNot() async {
    let bench = await Bench()
    await bench.drop()
    await bench.phone.wait(.seconds(1))
    await bench.comesBack()
    #expect(bench.showsRows)
    await bench.drop()
    #expect(bench.hasNoRows)

    await bench.phone.wait(.seconds(2))
    await bench.comesBack()
    for _ in 0..<14 {
      await bench.phone.wait(.seconds(5))
      if bench.phone.macs[bench.mac.id]?.asksInFlight ?? 0 > 0 {
        await bench.phone.theMac(bench.mac) { $0.answer(.success(Self.studio.answer)) }
      }
    }
    await bench.drop()
    #expect(bench.showsRows, "the connection had held for over a minute")
  }

  @Test
  func afterALockTheRowsShowWhileTheAppConnectsAndGoWithTheSecondFailure() async {
    let bench = await Bench()
    await bench.phone.send(.onScreenChanged(false))
    await bench.drop()
    #expect(bench.showsRows)
    await bench.phone.send(.onScreenChanged(true))
    #expect(bench.phone.state.macs.first?.phase == .connecting)
    #expect(bench.showsRows)
    await bench.refuse()
    #expect(bench.showsRows, "the first attempt after a lock is no second failure")
    await bench.phone.wait(.seconds(1))
    await bench.refuse()
    #expect(bench.hasNoRows)
  }

  @Test
  func aMacThatRefusesThisDeviceHasNoRowsAndOffersTryAgain() async {
    let bench = await Bench()
    await bench.drop()
    await bench.phone.wait(.seconds(1))
    await bench.refuse(.notAccepted)
    #expect(bench.hasNoRows)
    #expect(bench.shown?.status?.isStopped == true)
    #expect(bench.shown?.status?.text == MacConnectionFeature.StopReason.notAccepted.message)
  }

  @Test(arguments: [
    ("Kage isn't running.", 69), ("broken", 0),
  ])
  func aMacWhoseKageIsNotRunningOrWhoseSnapshotIsUnreadableHasNoRowsAndSaysWhy(answer: String, status: Int) async {
    let bench = await Bench()
    await bench.phone.wait(.seconds(5))
    let output = KageSSHOutput(
      exitStatus: status, output: Data(status == 0 ? answer.utf8 : "".utf8), errors: Data(answer.utf8))
    await bench.phone.theMac(bench.mac) { $0.answer(.success(output)) }
    #expect(bench.phone.state.macs.first?.phase == .connected)
    #expect(bench.phone.state.macs.first?.snapshotProblem != nil)
    #expect(bench.hasNoRows)
    #expect(bench.shown?.status?.text == bench.phone.state.macs.first?.snapshotProblem)
    await bench.phone.wait(.seconds(5))
    await bench.phone.theMac(bench.mac) { $0.answer(.success(Self.studio.answer)) }
    #expect(bench.showsRows)
  }

  @Test
  func anOlderKageKeepsItsRowsAndSaysThatItReportsNoNews() async {
    let bench = await Bench()
    #expect(bench.shown?.reportsNews == false)
    #expect(bench.showsRows)
  }

  @Test
  func allProjectsAndThePageOfAnAwayMacStillListWhatItLastReportedWithoutAnyMark() async throws {
    let bench = await Bench()
    let place = ProjectPlace(mac: bench.mac.id, project: "/app")
    let before = try #require(ProjectPageContent(bench.phone.state, place))
    #expect(before.worktrees[0].tabs.map(\.mark) == [.waiting, .working])
    #expect(bench.shown?.projects.map(\.sessionCount) == ["2 sessions"])
    await bench.phone.send(.sessionList(.pagesChanged([.project(place)])))

    await bench.drop()
    await bench.phone.wait(.seconds(1))
    await bench.refuse()
    #expect(bench.phone.state.sessionList.pages == [.project(place)])
    let away = try #require(ProjectPageContent(bench.phone.state, place))
    #expect(away.worktrees[0].tabs.map(\.title) == ["ask", "build"])
    #expect(away.worktrees[0].tabs.map(\.mark) == [nil, nil])
    #expect(away.status == bench.shown?.status)
    #expect(away.status != nil)
    #expect(bench.list.macsWithProjects.first?.projects.map(\.name) == ["app"])
    #expect(bench.list.macsWithProjects.first?.projects.map(\.sessionCount) == [nil])
    #expect(bench.list.quiet == nil, "nobody knows whether an agent runs there")
  }

  @Test(.timeLimit(.minutes(1)))
  func everyMacKeepsForgetThisMacAndAStoppedOneTryAgain() async throws {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    try #require(await app.window.becomes { app.mac.stage == .opening })
    app.mac.refuse(KageSSHError.notAccepted)
    let again = try #require(await reader.finds("Try Again"), "\(reader.labels)")
    #expect(await reader.menuTitles(inMenuOf: "Options for Studio") == ["Notifications…", "Forget This Mac"])
    #expect(again.accessibilityActivate())
    #expect(await app.window.becomes { app.mac.attempts == 2 })
  }
}
