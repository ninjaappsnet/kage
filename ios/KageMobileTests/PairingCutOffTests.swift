import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// A pairing that was cut off asks the Mac nothing more, and the one after it ends as if it had been the only one.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct PairingCutOffTests {
  enum Start: CaseIterable {
    case codeScanned
    case unlockedWithAScannedCode
    case requestAnswered
    case unlockedWithTheCodeShown
  }

  enum Held: CaseIterable {
    case requestsChannel
    case waitsLogin
    case snapshotsChannel
  }

  struct Row<Moment: Sendable>: CustomTestStringConvertible, Sendable {
    var moment: Moment
    var cutOff: CutOffPhone.CutOff

    var testDescription: String { "\(moment), \(cutOff)" }
  }

  nonisolated static let beforeItBegan: [Row<Start>] =
    Start.allCases.flatMap { [Row(moment: $0, cutOff: .appLeft), Row(moment: $0, cutOff: .sheetClosed)] } + [
      Row(moment: .requestAnswered, cutOff: .startOver), Row(moment: .unlockedWithTheCodeShown, cutOff: .startOver),
    ]

  nonisolated static let whileTheMacHolds: [Row<Held>] =
    Held.allCases.flatMap { [Row(moment: $0, cutOff: .appLeft), Row(moment: $0, cutOff: .sheetClosed)] } + [
      Row(moment: .waitsLogin, cutOff: .startOver), Row(moment: .snapshotsChannel, cutOff: .startOver),
    ]

  @Test
  func theTablesHaveEveryRow() {
    let before = Dictionary(grouping: Self.beforeItBegan, by: \.cutOff).mapValues(\.count)
    let held = Dictionary(grouping: Self.whileTheMacHolds, by: \.cutOff).mapValues(\.count)
    #expect(before == [.appLeft: 4, .sheetClosed: 4, .startOver: 2])
    #expect(held == [.appLeft: 3, .sheetClosed: 3, .startOver: 2])
  }

  @Test(.timeLimit(.minutes(1)), arguments: beforeItBegan)
  func whatIsCutOffBeforeItBeganAsksTheMacNothing(_ row: Row<Start>) async throws {
    let phone = try CutOffPhone(hasMac: row.cutOff == .sheetClosed)
    let invite = phone.mac.opensAWindow(until: CutOffPhone.windowEnds)
    await phone.opens()
    if row.cutOff == .sheetClosed { await phone.opensTheSheet() }
    switch row.moment {
    case .codeScanned:
      phone.cut(row.cutOff) { if case .pairing(.inviteScanned) = $0 { true } else { false } }
      await phone.scans(invite)
    case .requestAnswered:
      phone.cut(row.cutOff) { if case .pairing(.requestAnswered) = $0 { true } else { false } }
      await phone.scans(invite)
    case .unlockedWithAScannedCode:
      phone.mac.hold(.login)
      await phone.scans(invite)
      await phone.leaves()
      phone.mac.letGo()
      try #require(phone.state.pairing?.step == .sendingRequest)
    case .unlockedWithTheCodeShown:
      await phone.scans(invite)
      await phone.leaves()
      try #require(phone.digits != nil)
    }
    if row.moment == .unlockedWithAScannedCode || row.moment == .unlockedWithTheCodeShown {
      phone.cut(row.cutOff) { if case .pairing(.allowedChanged(true)) = $0 { true } else { false } }
      await phone.opens()
    }
    try await staysQuietAndPairsAfterwards(phone, row.cutOff, invite)
  }

  @Test(.timeLimit(.minutes(1)), arguments: whileTheMacHolds)
  func whatIsCutOffWhileTheMacHoldsItNeverReachesTheMac(_ row: Row<Held>) async throws {
    let phone = try CutOffPhone(hasMac: row.cutOff == .sheetClosed)
    let invite = phone.mac.opensAWindow(until: CutOffPhone.windowEnds)
    await phone.opens()
    if row.cutOff == .sheetClosed { await phone.opensTheSheet() }
    if row.moment == .requestsChannel { phone.mac.hold(.channel) }
    await phone.scans(invite)
    switch row.moment {
    case .requestsChannel: break
    case .waitsLogin:
      phone.mac.hold(.login)
      await phone.waitsForALook()
    case .snapshotsChannel:
      #expect(phone.mac.somebodyTypes(try #require(phone.digits)))
      phone.mac.hold(.channel)
      await phone.waitsForALook()
    }
    try #require(phone.mac.isHolding)
    phone.cut(row.cutOff)
    await phone.settle()
    phone.mac.letGo()
    await phone.settle()
    try await staysQuietAndPairsAfterwards(phone, row.cutOff, invite)
  }

  private func staysQuietAndPairsAfterwards(
    _ phone: CutOffPhone, _ cutOff: CutOffPhone.CutOff, _ invite: DevicePairingInvite
  ) async throws {
    let atTheCut = try #require(phone.atTheCut)
    for _ in 1...3 { await phone.waitsForALook() }
    #expect(phone.traces == atTheCut, "it went on after it was cut off")
    let isStillAsked = phone.digits != nil

    var now = invite
    if cutOff == .appLeft {
      await phone.opens()
    } else {
      now = phone.mac.opensAWindow(until: CutOffPhone.windowEnds)
      if cutOff == .sheetClosed { await phone.opensTheSheet() }
      await phone.scans(now)
    }
    let requests = isStillAsked && cutOff == .appLeft ? 0 : 1
    #expect(phone.mac.asked.commands == atTheCut.mac.commands + requests, "it asked more or less than once")
    let digits = try #require(phone.digits, "no code: \(String(describing: phone.state.pairing?.step))")
    #expect(digits == (try phone.digitsOfTheKeys(for: now)), "the code is of keys this device no longer has")
    #expect(phone.mac.somebodyTypes(digits))
    await phone.waitsForALook()
    let listed = cutOff == .sheetClosed ? ["Studio", "laptop"] : ["laptop"]
    #expect(phone.listed == listed)
    #expect(try phone.list.macs().map(\.macName) == listed)
    #expect(phone.state.pairing == nil)
    #expect(phone.failures == [])
  }

  @Test(.timeLimit(.minutes(1)))
  func aPairingNothingCutsOffAsksOnceAndEndsInTheList() async throws {
    let phone = try CutOffPhone(hasMac: false)
    try await phone.pairsUntilTheCodeIsTyped()
    await phone.waitsForALook()
    #expect(phone.mac.requests.count == 1)
    #expect(phone.listed == ["laptop"])
    #expect(try phone.list.macs().map(\.macName) == ["laptop"])
    #expect(phone.state.root == .projects && phone.state.pairing == nil && phone.failures == [])
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacThatHasConfirmedIsListedAlsoWhenTheAppIsLeftRightBehindIt() async throws {
    let phone = try CutOffPhone(hasMac: false)
    try await phone.pairsUntilTheCodeIsTyped()
    phone.cut(.appLeft) { if case .pairing(.macConfirmed) = $0 { true } else { false } }
    await phone.waitsForALook()
    try #require(phone.atTheCut != nil)
    #expect(phone.listed == ["laptop"])
    #expect(try phone.list.macs().map(\.macName) == ["laptop"])
    await phone.opens()
    #expect(phone.state.root == .projects && phone.state.pairing == nil && phone.failures == [])
  }

  @Test(.timeLimit(.minutes(1)))
  func aMacThatHasConfirmedIsListedAlsoWhenTheSheetIsClosedWhileItIsStored() async throws {
    let phone = try CutOffPhone(hasMac: true)
    try await phone.pairsUntilTheCodeIsTyped()
    phone.whileTheMacIsStored { phone.cut(.sheetClosed) }
    await phone.waitsForALook()
    try #require(phone.atTheCut != nil)
    #expect(try phone.list.macs().map(\.macName) == ["Studio", "laptop"])
    #expect(phone.listed == ["Studio", "laptop"], "it is stored, and the list doesn't know of it")
    #expect(phone.state.pairing == nil && phone.failures == [])
  }

  @Test(.timeLimit(.minutes(1)))
  func aListedMacPairedAgainClosesItsOwnSheetAndStaysOneMac() async throws {
    let phone = try CutOffPhone(hasMac: true, pairingWith: PairingMac("Studio"))
    let before = try phone.list.macs().map(\.id)
    let invite = try await phone.pairsUntilTheCodeIsTyped()
    await phone.waitsForALook()
    #expect(phone.state.pairing == nil, "its sheet stays open")
    #expect(try phone.list.macs().map(\.id) == before && !before.contains(invite.id))
    #expect(phone.listed == ["Studio"] && phone.failures == [])
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func theEndOfStoringAMacLeavesThePairingOfAnotherAsItIs(isStored: Bool) async throws {
    let phone = try CutOffPhone(hasMac: true)
    let earlier = PairedMac.studio("mini")
    try await phone.pairsUntilTheCodeIsTyped()
    phone.whileTheMacIsStored {
      let step = phone.state.pairing?.step
      #expect(step == .paired(.studio(name: "laptop")))
      phone.sendNow(
        .macStored(
          invite: earlier.id, isStored ? .success(earlier) : .failure(DeviceKeyStoreError.accessControl),
          .studio(name: "mini")))
      #expect(phone.state.pairing?.step == step, "the end of another pairing changed it")
    }
    await phone.waitsForALook()
    #expect(phone.listed == (isStored ? ["Studio", "mini", "laptop"] : ["Studio", "laptop"]))
    #expect(phone.state.pairing == nil && phone.failures == [])
  }

  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func aMacThatCannotBeStoredIsSaidOnlyWhileItsSheetIsOpen(isClosed: Bool) async throws {
    let phone = try CutOffPhone(hasMac: true)
    try await phone.pairsUntilTheCodeIsTyped()
    phone.theMacCannotBeStored()
    if isClosed { phone.cut(.sheetClosed) { if case .pairing(.macConfirmed) = $0 { true } else { false } } }
    await phone.waitsForALook()
    #expect(phone.listed == ["Studio"])
    let message = PairingFeature.Failure.notRemembered.localizedDescription
    #expect(phone.state.pairing?.step == (isClosed ? nil : .failed(message)))
  }

  /// In the whole app no such answer reaches the reducer, because an attempt looks at its permit before it answers.
  @Test(arguments: ["requestAnswered", "macConfirmed", "pairingFailed"])
  func anAnswerHandedToPairingByHandCountsOnlyWithThePermitItHolds(_ name: String) async throws {
    var state = PairingFeature.State(deviceName: "Contract iPhone", isAllowed: true)
    state.invite = PairingMac("laptop").opensAWindow(until: CutOffPhone.windowEnds)
    state.step = .showingCode("123456")
    state.attempt = SendPermit()
    let store = TestStore(initialState: state) { PairingFeature() }
    let answers: [String: PairingFeature.Action] = [
      "requestAnswered": .requestAnswered(SendPermit(), code: "654321"),
      "macConfirmed": .macConfirmed(SendPermit(), .studio()),
      "pairingFailed": .pairingFailed(SendPermit(), KageSSHError.keyUnusable),
    ]
    await store.send(try #require(answers[name]))
  }
}

extension CutOffPhone {
  @discardableResult
  fileprivate func pairsUntilTheCodeIsTyped() async throws -> DevicePairingInvite {
    let invite = mac.opensAWindow(until: Self.windowEnds)
    await opens()
    if state.root == .projects { await opensTheSheet() }
    await scans(invite)
    #expect(mac.somebodyTypes(try #require(digits)))
    return invite
  }
}
