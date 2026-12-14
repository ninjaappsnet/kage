import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct MacConnectionFeatureTests {
  private static let instant: Duration = .milliseconds(1)

  @Test
  func aConnectionThatKeepsFailingIsTriedAgainAfter1And2And4And8And16AndThenEvery30Seconds() async {
    let phone = PhoneWithMac()
    await phone.send(.onScreenChanged(true))
    #expect(phone.mac.attempts == 1)

    for (index, seconds) in [1, 2, 4, 8, 16, 30, 30, 30].enumerated() {
      await phone.theMac { $0.refuse(KageSSHError.unreachable) }
      #expect(phone.state.phase == .waiting)
      await phone.wait(.seconds(seconds) - Self.instant)
      #expect(phone.mac.attempts == index + 1, "tried again before \(seconds) s")
      await phone.wait(Self.instant)
      #expect(phone.mac.attempts == index + 2, "not tried again after \(seconds) s")
    }
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test(arguments: [(55, 2), (60, 1)])
  func theWaitStartsAgainFrom1SecondOnlyAfterAConnectionThatStayedUpForAMinute(seconds: Int, wait: Int) async {
    let phone = PhoneWithMac()
    await phone.connect()
    await phone.dropAndClose()
    await phone.wait(.seconds(1))
    await phone.theMac { $0.accept() }
    await phone.theMac { $0.answer(.success(MacSnapshot.studio().answer)) }
    for _ in 0..<(seconds / 5) {
      await phone.wait(.seconds(5))
      await phone.theMac { $0.answer(.success(MacSnapshot.studio().answer)) }
    }
    #expect(phone.state.phase == .connected)

    await phone.dropAndClose()
    let attempts = phone.mac.attempts
    await phone.wait(.seconds(wait) - Self.instant)
    #expect(phone.mac.attempts == attempts)
    await phone.wait(Self.instant)
    #expect(phone.mac.attempts == attempts + 1)
  }

  @Test
  func snapshotsAreAskedForEvery5SecondsOnTheProjectsScreenAndEvery10WhileATabIsOpen() async {
    let phone = PhoneWithMac()
    await phone.connect()
    #expect(phone.mac.asked == 1)

    var asks: [Int] = []
    func record(_ seconds: Int) async {
      asks = []
      for second in 1...seconds {
        let before = phone.mac.asked
        await phone.wait(.seconds(1))
        if phone.mac.asked > before { asks.append(second) }
        await phone.theMac { $0.answer(.success(MacSnapshot.studio().answer)) }
      }
    }
    await record(15)
    #expect(asks == [5, 10, 15])
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    await record(30)
    #expect(asks == [10, 20, 30])
    await phone.send(.viewed(.elsewhere))
    await record(20)
    #expect(asks == [10, 20])
    await phone.send(.viewed(.projects))
    await record(10)
    #expect(asks == [5, 10])
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test
  func anUnansweredSnapshotIsNotAskedAgainAndAfter10SecondsTheConnectionCountsAsDropped() async {
    let phone = PhoneWithMac()
    await phone.send(.onScreenChanged(true))
    await phone.theMac { $0.accept() }
    #expect(phone.mac.asked == 1)
    await phone.wait(.seconds(10) - Self.instant)
    #expect(phone.mac.asked == 1)
    #expect(phone.state.phase == .connected)
    #expect(!phone.mac.isToldToClose)

    await phone.wait(Self.instant)
    #expect(phone.state.phase == .waiting)
    #expect(phone.mac.isToldToClose)
    #expect(phone.status?.text == "The Mac didn't finish answering in time. Trying again…")
    #expect(phone.state.snapshot == .studio())
    await phone.theMac { $0.end() }
    await phone.wait(.seconds(1))
    #expect(phone.mac.attempts == 2)
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test
  func anAnswerThatWaitsBehindOthersIsWaitedForUntilASecondBeatInARowHeardNothing() async {
    let phone = PhoneWithMac()
    await phone.send(.onScreenChanged(true))
    await phone.theMac { $0.accept() }
    for second in 1...60 {
      await phone.wait(.seconds(1))
      if second.isMultiple(of: 9) { await phone.theMac { $0.sendPieceOfAnAnswer() } }
      #expect(phone.state.phase == .connected, "given up after \(second) s")
    }
    #expect(phone.mac.asked == 1)
    await phone.theMac { $0.sendPieceOfAnAnswer() }
    await phone.wait(.seconds(15) - Self.instant)
    #expect(phone.state.phase == .connected)
    await phone.wait(Self.instant)
    #expect(phone.state.phase == .waiting)
    #expect(phone.mac.isToldToClose)
    #expect(phone.status?.text == "The Mac didn't finish answering in time. Trying again…")
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test
  func aSessionThatKeepsPrintingKeepsItsConnectionAndALateAnswerIsFollowedByTheNextAsk() async {
    let phone = PhoneWithMac()
    await phone.connect()
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    await phone.theMac { $0.send(.screen("one")) }
    await phone.wait(.seconds(10))
    #expect(phone.mac.asked == 2)
    for piece in 1...10 {
      await phone.wait(.seconds(4))
      await phone.theMac { $0.send(.output("piece \(piece)")) }
      #expect(phone.session.isLive, "not live after \(piece * 4) s")
    }
    #expect(phone.mac.asked == 2)
    await phone.theMac { $0.answer(.success(MacSnapshot.studio().answer)) }
    await phone.wait(.seconds(5))
    #expect(phone.mac.asked == 3)
    #expect(phone.mac.attempts == 1)
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test
  func aRetryThatFallsDueWaitsUntilTheOldConnectionHasClosed() async {
    let phone = PhoneWithMac()
    await phone.send(.onScreenChanged(true))
    await phone.theMac { $0.accept() }
    await phone.theMac { $0.answer(.failure(KageSSHError.noAnswer)) }
    #expect(phone.mac.isToldToClose)
    await phone.wait(.seconds(20))
    #expect(phone.mac.attempts == 1)
    await phone.theMac { $0.end() }
    #expect(phone.mac.attempts == 2)
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test
  func leavingTheScreenClosesTheConnectionAndComingBackConnectsAtOnce() async {
    let phone = PhoneWithMac()
    await phone.connect()
    await phone.send(.onScreenChanged(false))
    #expect(phone.mac.isToldToClose)
    await phone.theMac { $0.end() }
    await phone.wait(.seconds(120))
    #expect(phone.mac.attempts == 1)
    await phone.send(.onScreenChanged(true))
    #expect(phone.mac.attempts == 2)

    await phone.send(.allowedChanged(false))
    #expect(phone.mac.isToldToClose)
    await phone.theMac { $0.end() }
    await phone.wait(.seconds(120))
    #expect(phone.mac.attempts == 2)
    await phone.send(.allowedChanged(true))
    #expect(phone.mac.attempts == 3)
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }

  @Test(arguments: [
    (KageSSHError.hostIdentityChanged as any Error, MacConnectionFeature.StopReason.hostIdentityChanged),
    (KageSSHError.notAccepted, .notAccepted),
  ])
  func aRefusalStopsEveryRetryAndSaysWhyUntilTheUserAsksAgain(
    error: any Error, reason: MacConnectionFeature.StopReason
  ) async {
    let phone = PhoneWithMac()
    await phone.send(.onScreenChanged(true))
    await phone.theMac { $0.refuse(error) }
    #expect(phone.state.phase == .stopped(reason))
    #expect(phone.status?.text == reason.message)
    #expect(phone.status?.isStopped == true)
    await phone.wait(.seconds(120))
    await phone.send(.onScreenChanged(false))
    await phone.send(.onScreenChanged(true))
    await phone.send(.allowedChanged(false))
    await phone.send(.allowedChanged(true))
    #expect(phone.mac.attempts == 1)
    #expect(phone.state.phase == .stopped(reason))

    await phone.send(.tryAgainTapped)
    #expect(phone.mac.attempts == 2)
    #expect(phone.state.phase == .connecting)
  }

  @Test(arguments: [KageSSHError.keyUnusable as any Error, CocoaError(.featureUnsupported)])
  func aKeyThatCannotBeUsedStopsEveryRetryUntilTheUserAsksAgainOrOpensTheAppAgain(error: any Error) async {
    let phone = PhoneWithMac()
    await phone.send(.onScreenChanged(true))
    await phone.theMac { $0.refuse(error) }
    #expect(phone.state.phase == .stopped(.keyUnusable))
    #expect(phone.status?.text == MacConnectionFeature.StopReason.keyUnusable.message)
    await phone.wait(.seconds(120))
    #expect(phone.mac.attempts == 1)

    await phone.send(.tryAgainTapped)
    #expect(phone.mac.attempts == 2)
    await phone.theMac { $0.refuse(error) }
    await phone.send(.onScreenChanged(false))
    await phone.send(.allowedChanged(false))
    await phone.send(.onScreenChanged(true))
    #expect(phone.mac.attempts == 2)
    #expect(phone.status?.isStopped == false, "the key is blamed for the Face ID that went with the lock")
    await phone.send(.allowedChanged(true))
    #expect(phone.mac.attempts == 3)
    #expect(phone.state.phase == .connecting)
  }

  @Test
  func keysThisDeviceCannotUseStopTheConnectionBeforeTheMacIsAsked() async {
    let phone = PhoneWithMac(holdsKeys: true)
    await phone.send(.onScreenChanged(true))
    await phone.theMac { $0.refuseKey() }
    #expect(phone.state.phase == .stopped(.keyUnusable))
    #expect(phone.mac.endpoints.isEmpty)
    await phone.wait(.seconds(120))
    #expect(phone.mac.attempts == 1)
  }

  @Test
  func forgettingAMacAfterAStopRemovesItFromTheListAndFromTheKeychain() async throws {
    let keychain = MemoryMacsKeychain()
    let list = PairedMacList(keychain: keychain.client, service: "test")
    let kept = try list.add(.studio("Kept"))
    let forgotten = try list.add(.studio("Forgotten"))
    let phone = PhoneWithMacs([kept, forgotten], list: list)
    await phone.send(.onScreenChanged(true))
    await phone.theMac(forgotten) { $0.refuse(KageSSHError.hostIdentityChanged) }
    #expect(ProjectsContent(phone.state.shownMacs).macs.map { $0.status?.isStopped } == [false, true])

    await phone.send(.forgetTapped(forgotten.id))
    #expect(try list.macs() == [kept, forgotten])
    await phone.send(.alert(.presented(.forgetConfirmed(forgotten.id))))
    #expect(phone.state.macs.ids == [kept.id])
    #expect(try list.macs() == [kept])
    await phone.wait(.seconds(120))
    #expect(phone.macs[forgotten.id]?.attempts == 1)
  }

  @Test
  func forgettingAConnectedMacClosesItsConnection() async throws {
    let keychain = MemoryMacsKeychain()
    let list = PairedMacList(keychain: keychain.client, service: "test")
    let mac = try list.add(.studio())
    let phone = PhoneWithMacs([mac], list: list)
    await phone.send(.onScreenChanged(true))
    await phone.theMac(mac) { $0.accept() }
    await phone.send(.forgetTapped(mac.id))
    await phone.send(.alert(.presented(.forgetConfirmed(mac.id))))
    #expect(phone.macs[mac.id]?.isToldToClose == true)
    #expect(phone.state.shownMacs.isEmpty)
    await phone.theMac(mac) { $0.end() }
    #expect(phone.state.macs.isEmpty)
    await phone.wait(.seconds(120))
    #expect(phone.macs[mac.id]?.attempts == 1)
    #expect(try keychain.items.isEmpty)
  }

  @Test
  func aTabShowsItsScreenSaysWhenItIsNotLiveAndKeepsTheLastScreenWhileTheConnectionIsDown() async {
    let phone = PhoneWithMac()
    await phone.connect()
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    #expect(phone.mac.channels.map(\.session) == [MacSnapshot.session(MacSnapshot.firstTab)])
    #expect(phone.session.title == "claude")
    #expect(phone.session.notice == SessionContent.Notice(text: "Loading the screen…", isWorking: true))
    await phone.theMac { $0.send(.screen("one")) }
    await phone.theMac { $0.send(.output("two")) }
    #expect(phone.shown == [.screen("one"), .output("two")])
    #expect(phone.session.isLive && phone.session.notice == nil)

    await phone.dropAndClose()
    #expect(phone.shown == [.screen("one"), .output("two")])
    #expect(!phone.session.isLive && phone.session.hasScreen)
    #expect(phone.session.notice?.text == "Not live. The Mac closed the connection. Trying again…")
    await phone.wait(.seconds(1))
    await phone.theMac { $0.accept() }
    #expect(!phone.session.isLive && phone.session.hasScreen)
    await phone.theMac { $0.send(.screen("three")) }
    #expect(phone.shown == [.screen("three")])
    #expect(phone.session.isLive)

    await phone.send(.viewed(.tab(MacSnapshot.secondTab)))
    #expect(phone.shown.isEmpty)
    #expect(!phone.session.hasScreen)
    #expect(phone.mac.channels.map(\.session) == [MacSnapshot.session(MacSnapshot.secondTab)])
  }

  @Test
  func anEndedSessionSaysSoAndIsWatchedAgainOnlyOnceALaterSnapshotSaysItRuns() async {
    let phone = PhoneWithMac()
    await phone.connect()
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    await phone.theMac { $0.send(.screen("one")) }
    await phone.wait(.seconds(10))
    await phone.theMac { $0.send(.ended) }
    #expect(phone.session.notice?.text == "This session has ended.")
    #expect(phone.session.hasScreen && !phone.session.isLive)
    await phone.theMac { $0.answer(.success(MacSnapshot.studio().answer)) }
    #expect(phone.mac.channels.isEmpty, "watched again because of a snapshot asked for before the session ended")
    await phone.wait(.seconds(10))
    await phone.theMac { $0.answer(.success(MacSnapshot.studio(firstRuns: false).answer)) }
    #expect(phone.mac.channels.isEmpty)
    #expect(phone.session.notice?.text == "This session has ended.")
    await phone.wait(.seconds(10))
    await phone.theMac { $0.answer(.success(MacSnapshot.studio().answer)) }
    #expect(phone.mac.channels.count == 1)
  }

  @Test
  func aTabWithoutARunningSessionSaysSoAndIsWatchedOnceItRuns() async {
    let phone = PhoneWithMac()
    await phone.connect(answering: .studio(firstRuns: false))
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    #expect(phone.mac.channels.isEmpty)
    #expect(phone.session.notice?.text == "This tab has no running session on the Mac.")
    await phone.wait(.seconds(10))
    await phone.theMac { $0.answer(.success(MacSnapshot.studio(firstRuns: nil).answer)) }
    #expect(phone.mac.channels.count == 1)
  }

  @Test
  func aWatchThatFailsAloneKeepsTheConnectionAndIsTriedAgainWithTheNextSnapshot() async {
    let phone = PhoneWithMac()
    await phone.connect()
    await phone.send(.viewed(.tab(MacSnapshot.firstTab)))
    await phone.theMac { $0.failChannel() }
    #expect(phone.state.phase == .connected)
    #expect(phone.session.notice?.text == "Not live. The Mac couldn't show this session. Trying again…")
    await phone.wait(.seconds(10))
    await phone.theMac { $0.answer(.success(MacSnapshot.studio().answer)) }
    #expect(phone.mac.channels.count == 1)
    #expect(phone.mac.attempts == 1)
  }

  @Test
  func aMacWhoseKageIsNotRunningSaysSoAndIsAskedAgain() async {
    let phone = PhoneWithMac(snapshot: nil)
    await phone.send(.onScreenChanged(true))
    #expect(phone.status == ConnectionStatus(text: "Connecting…", isWorking: true))
    await phone.theMac { $0.accept() }
    #expect(phone.status == ConnectionStatus(text: "Loading projects…", isWorking: true))
    await phone.theMac { $0.answer(.success(KageSSHOutput(exitStatus: 69, output: Data()))) }
    #expect(phone.status == ConnectionStatus(text: "Kage isn't running on this Mac."))
    #expect(phone.state.phase == .connected)
    await phone.wait(.seconds(5))
    await phone.theMac { $0.answer(.success(KageSSHOutput(exitStatus: 0, output: Data("{}".utf8)))) }
    #expect(phone.status == ConnectionStatus(text: "This Mac's answer couldn't be read. Update Kage on it."))
    await phone.wait(.seconds(5))
    await phone.theMac { $0.answer(.success(MacSnapshot.studio().answer)) }
    #expect(phone.status == nil)
    #expect(phone.state.snapshot == .studio())
  }

  @Test
  func pairingTheSameMacAgainEndsAStopAndConnectsToItsNewAddress() async {
    let phone = PhoneWithMac()
    await phone.send(.onScreenChanged(true))
    await phone.theMac { $0.refuse(KageSSHError.notAccepted) }
    await phone.send(.pairedAgain(.studio(id: phone.state.id, address: "192.0.2.7")))
    #expect(phone.mac.endpoints.map(\.addresses) == [["192.0.2.1"], ["192.0.2.7"]])
    await phone.theMac { $0.accept() }

    await phone.send(.pairedAgain(.studio(id: phone.state.id, address: "192.0.2.8")))
    #expect(phone.mac.isToldToClose && phone.mac.attempts == 2)
    await phone.theMac { $0.end() }
    #expect(phone.mac.endpoints.last?.addresses == ["192.0.2.8"])
    #expect(phone.mac.problems.isEmpty, "\(phone.mac.problems)")
  }
}
