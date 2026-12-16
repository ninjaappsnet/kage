import AppKit
import ComposableArchitecture
import CoreImage
import Foundation
import Testing

@testable import supacode

@MainActor
struct DeviceSettingsFeatureTests {
  private nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
  private nonisolated static let offer = DeviceAccessOffer(
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!,
    inviteText: "kage-pair:abc",
    expiresAt: now.addingTimeInterval(300)
  )

  private nonisolated static let secondOffer = DeviceAccessOffer(
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000D2")!,
    inviteText: "kage-pair:def",
    expiresAt: now.addingTimeInterval(300)
  )

  private nonisolated static func device(_ name: String, id: String, addedAt: Date = now) throws -> PairedDevice {
    PairedDevice(
      id: UUID(uuidString: id)!, name: name, viewKey: try DeviceGateHost.makeKey(),
      typingKey: try DeviceGateHost.makeKey(), addedAt: addedAt)
  }

  private static func makeStore(
    _ configure: (inout DeviceAccessClient) -> Void = { _ in }
  ) -> (TestStoreOf<DeviceSettingsFeature>, TestClock<Duration>) {
    var client = DeviceAccessClient.testValue
    configure(&client)
    let clock = TestClock()
    let store = TestStore(initialState: DeviceSettingsFeature.State()) {
      DeviceSettingsFeature()
    } withDependencies: {
      $0.deviceAccessClient = client
      $0.continuousClock = clock
      $0.date = .constant(now)
    }
    return (store, clock)
  }

  private static func openWindow(
    _ configure: (inout DeviceAccessClient) -> Void = { _ in }
  ) async -> (TestStoreOf<DeviceSettingsFeature>, TestClock<Duration>) {
    let (store, clock) = makeStore { client in
      client.startPairing = { offer }
      client.cancelPairing = { _ in }
      configure(&client)
    }
    await store.send(.addDeviceTapped) { $0.isStarting = true }
    await store.receive(\.pairingStarted.success) {
      $0.isStarting = false
      $0.pairing = DeviceSettingsFeature.Pairing(offer: offer)
    }
    return (store, clock)
  }

  private static func cancel(_ store: TestStoreOf<DeviceSettingsFeature>) async {
    await store.send(.cancelTapped) {
      $0.pairing?.isClosing = true
      $0.pairing?.failure = nil
    }
    await store.receive(\.cancelFinished) { $0.pairing = nil }
  }

  @Test func theListShowsEachDevicesNameAccessAndDateAdded() async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let (store, _) = Self.makeStore { $0.devices = { [phone] } }
    await store.send(.task)
    await store.receive(\.devicesLoaded.success, [phone]) { $0.devices = [phone] }
    let rows = store.state.devices.map {
      DeviceRowLine.lines(for: $0, locale: Locale(identifier: "en_US"), timeZone: .gmt)
    }
    #expect(
      rows == [[.name("Ada's iPhone"), .access("View · Typing with Face ID"), .added("Added Jan 15, 2027")]])
  }

  @Test func aFailedListShowsWhy() async {
    struct Failure: LocalizedError { var errorDescription: String? { "Can't read devices." } }
    let (store, _) = Self.makeStore { $0.devices = { throw Failure() } }
    await store.send(.task)
    await store.receive(\.devicesLoaded.failure) { $0.listFailure = "Can't read devices." }
  }

  @Test func addDeviceWithRemoteLoginOnOpensAWindowAndShowsTheInviteAndCodeField() async {
    let (store, _) = await Self.openWindow()
    #expect(store.state.pairing?.offer.inviteText == "kage-pair:abc")
    #expect(store.state.pairing?.code == "")
    await Self.cancel(store)
  }

  @Test func addDeviceWithRemoteLoginOffSaysSoOpensNoWindowAndRemovesAnExpiredWindowsKey() async throws {
    let mac = try LiveMac(isRemoteLoginOn: false)
    defer { mac.remove() }
    try mac.leaveExpiredWindow()
    #expect(try mac.keyLines().count == 2)
    let (store, _) = Self.makeStore { $0 = mac.client }
    await store.send(.addDeviceTapped) { $0.isStarting = true }
    await store.receive(\.pairingStarted.failure) {
      $0.isStarting = false
      $0.addFailure = DevicePairingProblem.remoteLoginOff.errorDescription
    }
    #expect(store.state.pairing == nil)
    #expect(store.state.addFailure?.contains("System Settings") == true)
    #expect(try mac.keyLines() == [LiveMac.ownLine])
  }

  @Test func theCodeFieldKeepsSixDigitsOnly() async {
    let (store, _) = await Self.openWindow()
    await store.send(.codeChanged("12a3-45 6789")) { $0.pairing?.code = "123456" }
    await store.send(.codeChanged("12")) { $0.pairing?.code = "12" }
    await Self.cancel(store)
  }

  @Test func confirmNeedsAllSixDigits() async {
    let confirmed = LockIsolated(0)
    let (store, _) = await Self.openWindow { client in
      client.confirmPairing = { _, _ in
        confirmed.withValue { $0 += 1 }
        throw DevicePairingProblem.wrongCode
      }
    }
    await store.send(.codeChanged("1234")) { $0.pairing?.code = "1234" }
    await store.send(.confirmTapped)
    #expect(confirmed.value == 0)
    await Self.cancel(store)
  }

  @Test func aRightCodeAddsTheDeviceRefreshesTheListAndClosesTheWindow() async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let confirmed = LockIsolated<[String]>([])
    let (store, _) = await Self.openWindow { client in
      client.confirmPairing = { id, code in
        confirmed.withValue { $0.append("\(id.uuidString) \(code)") }
        return phone
      }
      client.devices = { [phone] }
    }
    await store.send(.codeChanged("123456")) { $0.pairing?.code = "123456" }
    await store.send(.confirmTapped) { $0.pairing?.isConfirming = true }
    await store.receive(\.confirmFinished) { $0.pairing = nil }
    await store.receive(\.devicesLoaded.success, [phone]) { $0.devices = [phone] }
    #expect(confirmed.value == ["\(Self.offer.id.uuidString) 123456"])
  }

  @Test func aWrongCodeShowsTheErrorAndKeepsTheWindow() async {
    let (store, _) = await Self.openWindow { $0.confirmPairing = { _, _ in throw DevicePairingProblem.wrongCode } }
    await store.send(.codeChanged("000000")) { $0.pairing?.code = "000000" }
    await store.send(.confirmTapped) { $0.pairing?.isConfirming = true }
    await store.receive(\.confirmFinished) {
      $0.pairing?.isConfirming = false
      $0.pairing?.failure = DevicePairingProblem.wrongCode.errorDescription
    }
    #expect(store.state.pairing?.isClosed == false)
    await store.send(.codeChanged("111111")) {
      $0.pairing?.code = "111111"
      $0.pairing?.failure = nil
    }
    await Self.cancel(store)
  }

  @Test func aSharedCodeShowsTheErrorAndKeepsTheWindow() async {
    let (store, _) = await Self.openWindow { $0.confirmPairing = { _, _ in throw DevicePairingProblem.sharedCode } }
    await store.send(.codeChanged("000000")) { $0.pairing?.code = "000000" }
    await store.send(.confirmTapped) { $0.pairing?.isConfirming = true }
    await store.receive(\.confirmFinished) {
      $0.pairing?.isConfirming = false
      $0.pairing?.failure = DevicePairingProblem.sharedCode.errorDescription
    }
    await Self.cancel(store)
  }

  @Test func aClosedWindowShowsTheErrorAndStopsAcceptingCodes() async {
    let (store, _) = await Self.openWindow { $0.confirmPairing = { _, _ in throw DevicePairingProblem.windowClosed } }
    await store.send(.codeChanged("000000")) { $0.pairing?.code = "000000" }
    await store.send(.confirmTapped) { $0.pairing?.isConfirming = true }
    await store.receive(\.confirmFinished) {
      $0.pairing?.isConfirming = false
      $0.pairing?.isClosed = true
      $0.pairing?.failure = DevicePairingProblem.windowClosed.errorDescription
    }
    await store.send(.cancelTapped) { $0.pairing = nil }
  }

  @Test func cancelClosesTheWindowOnTheMac() async {
    let cancelled = LockIsolated<[UUID]>([])
    let (store, _) = await Self.openWindow { client in
      client.cancelPairing = { id in cancelled.withValue { $0.append(id) } }
    }
    await Self.cancel(store)
    await store.finish()
    #expect(cancelled.value == [Self.offer.id])
  }

  @Test func aWindowTheMacCouldNotCloseStaysShownWithTheReasonAndCanBeCancelledAgain() async {
    struct Failure: LocalizedError { var errorDescription: String? { "Can't write authorized_keys." } }
    let attempts = LockIsolated(0)
    let (store, _) = await Self.openWindow { client in
      client.cancelPairing = { _ in
        let attempt = attempts.withValue { count in
          count += 1
          return count
        }
        if attempt == 1 { throw Failure() }
      }
    }
    store.exhaustivity = .off
    await store.send(.cancelTapped)
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.pairing?.offer == Self.offer)
    #expect(store.state.pairing?.failure == "Can't write authorized_keys.")
    #expect(!store.state.canAddDevice)
    await store.send(.cancelTapped)
    await store.finish()
    await store.skipReceivedActions()
    #expect(store.state.pairing == nil)
    #expect(attempts.value == 2)
  }

  @Test func cancellingAWindowThatIsAlreadyGoneDismissesIt() async {
    let (store, _) = await Self.openWindow { $0.cancelPairing = { _ in throw DevicePairingProblem.noWindow } }
    await Self.cancel(store)
  }

  @Test(arguments: [nil, DevicePairingProblem.noWindow, .remoteLoginOff])
  func aLateAnswerToCancellingOneWindowLeavesTheNextWindowAlone(answer: DevicePairingProblem?) async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let (confirm, cancel) = (AsyncGate(), AsyncGate())
    let offers = LockIsolated([Self.offer, Self.secondOffer])
    let (store, _) = await Self.openWindow { client in
      client.startPairing = { offers.withValue { $0.removeFirst() } }
      client.devices = { [phone] }
      client.confirmPairing = { _, _ in
        await confirm.wait()
        return phone
      }
      client.cancelPairing = { id in
        guard id == Self.offer.id else { return }
        await cancel.wait()
        if let answer { throw answer }
      }
    }
    store.exhaustivity = .off
    await store.send(.codeChanged("123456"))
    await store.send(.confirmTapped)
    await store.send(.cancelTapped)
    confirm.open()
    await store.receive(\.confirmFinished)
    await store.send(.addDeviceTapped)
    await store.receive(\.pairingStarted)
    cancel.open()
    await store.receive(\.cancelFinished)
    #expect(store.state.pairing == DeviceSettingsFeature.Pairing(offer: Self.secondOffer))
    await store.send(.cancelTapped)
    await store.receive(\.cancelFinished)
    #expect(store.state.pairing == nil)
    await store.finish()
  }

  @Test func aListReadBeforeARemovalNeverBringsTheRemovedDeviceBack() async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let tablet = try Self.device("Ada's iPad", id: "00000000-0000-0000-0000-0000000000A2")
    let gate = AsyncGate()
    let loads = LockIsolated(0)
    let (store, _) = Self.makeStore { client in
      client.removeDevice = { _ in }
      client.devices = {
        let load = loads.withValue { count in
          count += 1
          return count
        }
        guard load == 1 else { return [tablet] }
        await gate.wait()
        return [phone, tablet]
      }
    }
    store.exhaustivity = .off
    await store.send(.task)
    await store.send(.removeTapped(phone))
    await store.send(.alert(.presented(.confirmRemove(phone.id))))
    await store.receive(\.devicesLoaded.success, [tablet])
    gate.open()
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(loads.value == 2)
    #expect(store.state.devices == [tablet])
  }

  @Test func theWindowClosesItselfWhenItExpires() async {
    let swept = LockIsolated(0)
    let (store, clock) = await Self.openWindow { client in
      client.sweepExpiredPairings = { swept.withValue { $0 += 1 } }
    }
    await clock.advance(by: .seconds(300))
    await store.receive(\.windowExpired) {
      $0.pairing?.isClosed = true
      $0.pairing?.failure = DevicePairingProblem.windowClosed.errorDescription
    }
    await store.finish()
    #expect(swept.value == 1)
    await store.send(.cancelTapped) { $0.pairing = nil }
  }

  @Test func addDeviceClickedTwiceBeforeTheAnswerOpensOneWindow() async {
    let gate = AsyncGate()
    let started = LockIsolated(0)
    let (store, _) = Self.makeStore { client in
      client.startPairing = {
        started.withValue { $0 += 1 }
        await gate.wait()
        return Self.offer
      }
      client.cancelPairing = { _ in }
    }
    store.exhaustivity = .off
    await store.send(.addDeviceTapped)
    await store.send(.addDeviceTapped)
    gate.open()
    await store.receive(\.pairingStarted)
    #expect(store.state.pairing?.offer == Self.offer)
    await store.send(.addDeviceTapped)
    await store.send(.cancelTapped)
    await store.receive(\.cancelFinished)
    await store.finish()
    #expect(started.value == 1)
    #expect(store.state.pairing == nil)
  }

  @Test func addDeviceIsOfferedOnlyWhileNoWindowIsOpenOrBeingOpened() async {
    let (store, _) = Self.makeStore { client in
      client.startPairing = { Self.offer }
      client.cancelPairing = { _ in }
    }
    #expect(store.state.canAddDevice)
    await store.send(.addDeviceTapped) { $0.isStarting = true }
    #expect(!store.state.canAddDevice)
    await store.receive(\.pairingStarted.success) {
      $0.isStarting = false
      $0.pairing = DeviceSettingsFeature.Pairing(offer: Self.offer)
    }
    #expect(!store.state.canAddDevice)
    await store.send(.addDeviceTapped)
    await Self.cancel(store)
    #expect(store.state.canAddDevice)
  }

  @Test func theExpiryOfAnotherWindowLeavesTheShownWindowOpen() async {
    let (store, _) = await Self.openWindow()
    await store.send(.windowExpired(Self.secondOffer.id))
    await Self.cancel(store)
  }

  private static func openSecondWindowWhileTheFirstConfirmIsInFlight(
    _ gate: AsyncGate, firstAnswer: @escaping @Sendable () throws -> PairedDevice,
    secondAnswer: @escaping @Sendable () async throws -> PairedDevice, devices: [PairedDevice] = []
  ) async -> TestStoreOf<DeviceSettingsFeature> {
    let offers = LockIsolated([offer, secondOffer])
    let (store, _) = makeStore { client in
      client.startPairing = { offers.withValue { $0.removeFirst() } }
      client.cancelPairing = { _ in }
      client.devices = { devices }
      client.confirmPairing = { id, _ in
        guard id == offer.id else { return try await secondAnswer() }
        await gate.wait()
        return try firstAnswer()
      }
    }
    store.exhaustivity = .off
    await store.send(.addDeviceTapped)
    await store.receive(\.pairingStarted)
    await store.send(.codeChanged("123456"))
    await store.send(.confirmTapped)
    await store.send(.cancelTapped)
    await store.receive(\.cancelFinished)
    await store.send(.addDeviceTapped)
    await store.receive(\.pairingStarted)
    return store
  }

  @Test func aLateSuccessOfACancelledWindowRefreshesTheListAndKeepsTheShownWindow() async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let gate = AsyncGate()
    let store = await Self.openSecondWindowWhileTheFirstConfirmIsInFlight(
      gate, firstAnswer: { phone }, secondAnswer: { phone }, devices: [phone])
    await store.send(.codeChanged("65"))
    gate.open()
    await store.receive(\.confirmFinished)
    await store.receive(\.devicesLoaded)
    #expect(store.state.devices == [phone])
    #expect(store.state.pairing?.offer == Self.secondOffer)
    #expect(store.state.pairing?.code == "65")
    await store.send(.cancelTapped)
  }

  @Test func aLateFailureOfACancelledWindowLeavesTheShownWindowWaitingForItsOwnAnswer() async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let (first, second) = (AsyncGate(), AsyncGate())
    let store = await Self.openSecondWindowWhileTheFirstConfirmIsInFlight(
      first, firstAnswer: { throw DevicePairingProblem.windowClosed },
      secondAnswer: {
        await second.wait()
        return phone
      })
    await store.send(.codeChanged("654321"))
    await store.send(.confirmTapped)
    first.open()
    await store.receive(\.confirmFinished)
    #expect(
      store.state.pairing
        == DeviceSettingsFeature.Pairing(offer: Self.secondOffer, code: "654321", isConfirming: true))
    second.open()
    await store.receive(\.confirmFinished)
    #expect(store.state.pairing == nil)
    await store.finish()
  }

  @Test func aWrongCodeAnsweredAfterTheWindowExpiredKeepsItClosed() async {
    let gate = AsyncGate()
    let (store, clock) = await Self.openWindow { client in
      client.sweepExpiredPairings = {}
      client.confirmPairing = { _, _ in
        await gate.wait()
        throw DevicePairingProblem.wrongCode
      }
    }
    store.exhaustivity = .off
    await store.send(.codeChanged("000000"))
    await store.send(.confirmTapped)
    await clock.advance(by: .seconds(300))
    await store.receive(\.windowExpired)
    gate.open()
    await store.receive(\.confirmFinished)
    #expect(store.state.pairing?.isClosed == true)
  }

  @Test func removingAsksFirstAndThenRemovesAndRefreshes() async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let tablet = try Self.device("Ada's iPad", id: "00000000-0000-0000-0000-0000000000A2")
    let removed = LockIsolated<[UUID]>([])
    let (store, _) = Self.makeStore { client in
      client.removeDevice = { id in removed.withValue { $0.append(id) } }
      client.devices = { [tablet] }
    }
    await store.send(.removeTapped(phone)) { $0.alert = .removeDevice(phone) }
    #expect(removed.value.isEmpty)
    await store.send(.alert(.presented(.confirmRemove(phone.id)))) { $0.alert = nil }
    await store.receive(\.removeFinished.success, phone.id)
    await store.receive(\.devicesLoaded.success, [tablet]) { $0.devices = [tablet] }
    #expect(removed.value == [phone.id])
  }

  @Test func decliningTheConfirmationRemovesNothing() async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let (store, _) = Self.makeStore()
    await store.send(.removeTapped(phone)) { $0.alert = .removeDevice(phone) }
    await store.send(.alert(.dismiss)) { $0.alert = nil }
  }

  @Test func aFailedRemovalShowsWhy() async throws {
    let phone = try Self.device("Ada's iPhone", id: "00000000-0000-0000-0000-0000000000A1")
    let (store, _) = Self.makeStore { $0.removeDevice = { _ in throw DeviceRegistryProblem.unknownDevice } }
    await store.send(.removeTapped(phone)) { $0.alert = .removeDevice(phone) }
    await store.send(.alert(.presented(.confirmRemove(phone.id)))) { $0.alert = nil }
    await store.receive(\.removeFinished.failure) {
      $0.listFailure = DeviceRegistryProblem.unknownDevice.errorDescription
    }
  }

  @Test func theLaunchSweepAsksTheClientOnce() async {
    let swept = LockIsolated(0)
    let (store, _) = Self.makeStore { $0.sweepExpiredPairings = { swept.withValue { $0 += 1 } } }
    await store.send(.sweepOnLaunch)
    await store.finish()
    #expect(swept.value == 1)
  }

  @Test func theAddSectionOffersAButtonUntilAWindowIsOpen() {
    var state = DeviceSettingsFeature.State()
    #expect(state.addParts == [.addButton(isEnabled: true)])
    state.isStarting = true
    #expect(state.addParts == [.addButton(isEnabled: false)])
    state.isStarting = false
    state.addFailure = "Remote Login is off."
    #expect(state.addParts == [.addButton(isEnabled: true), .failure("Remote Login is off.")])
  }

  @Test func anOpenWindowShowsTheQRCodeAndTheCodeField() {
    let open: [DeviceAddPart] = [
      .qrCode(inviteText: "kage-pair:abc"), .scanHint, .countdown(until: Self.offer.expiresAt), .codeField,
    ]
    var state = DeviceSettingsFeature.State(pairing: DeviceSettingsFeature.Pairing(offer: Self.offer))
    #expect(state.addParts == open + [.dismissButton(isClosed: false, isEnabled: true)])
    state.pairing?.isConfirming = true
    #expect(state.addParts == open + [.dismissButton(isClosed: false, isEnabled: true)])
    state.pairing?.isConfirming = false
    state.pairing?.isClosing = true
    #expect(state.addParts == open + [.dismissButton(isClosed: false, isEnabled: false)])
    state.pairing?.isClosing = false
    state.pairing?.failure = "No device shows that code."
    #expect(
      state.addParts
        == open + [.failure("No device shows that code."), .dismissButton(isClosed: false, isEnabled: true)])
  }

  @Test func aClosedWindowShowsOnlyWhyAndDone() {
    let state = DeviceSettingsFeature.State(
      pairing: DeviceSettingsFeature.Pairing(offer: Self.offer, failure: "It has closed.", isClosed: true))
    #expect(state.addParts == [.failure("It has closed."), .dismissButton(isClosed: true, isEnabled: true)])
  }

  @Test func theSettingsSidebarOffersTheSectionAndItsPane() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let source = try String(
      contentsOf: root.appending(path: "supacode/Features/Settings/Views/SettingsView.swift"), encoding: .utf8)
    let words = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    #expect(
      words.contains(
        #"Label("iPhone & iPad", systemImage: "iphone") .appFont(.body) .tag(SettingsSection.devices)"#))
    #expect(words.contains("case .devices: DeviceSettingsView(store: deviceSettingsStore)"))
  }

  @Test func theLiveClientListsTheDevicesOfItsHome() async throws {
    let mac = try LiveMac()
    defer { mac.remove() }
    #expect(try await mac.client.devices().isEmpty)
    let phone = try mac.addDevice("Ada's iPhone")
    #expect(try await mac.client.devices() == [phone])
  }

  @Test func theLiveClientTakesARemovedDevicesKeysAway() async throws {
    let mac = try LiveMac()
    defer { mac.remove() }
    let phone = try mac.addDevice("Ada's iPhone")
    let tablet = try mac.addDevice("Ada's iPad")
    #expect(try mac.lines(with: phone).count == 2)
    try await mac.client.removeDevice(phone.id)
    #expect(try mac.lines(with: phone).isEmpty)
    #expect(try mac.lines(with: tablet).count == 2)
    #expect(try mac.keyLines().contains(LiveMac.ownLine))
    #expect(try await mac.client.devices() == [tablet])
  }

  @Test func theLiveClientEndsARemovedDevicesConnections() async throws {
    let mac = try LiveMac()
    defer { mac.remove() }
    let phone = try mac.addDevice("Ada's iPhone")
    let tablet = try mac.addDevice("Ada's iPad")
    let connections = try [phone, tablet].map { device in
      let process = Process()
      process.executableURL = URL(filePath: "/bin/sleep")
      process.arguments = ["60"]
      try process.run()
      try mac.record(device, process: process.processIdentifier)
      return process
    }
    defer { for connection in connections { connection.terminate() } }
    try await mac.client.removeDevice(phone.id)
    #expect(connections.map { ProcessIdentity.of($0.processIdentifier) != nil } == [false, true])
  }

  @Test func theLiveClientOpensAWindowWhoseKeyRunsItsCLIAndCancelsIt() async throws {
    let mac = try LiveMac()
    defer { mac.remove() }
    let offer = try await mac.client.startPairing()
    let invite = try #require(DevicePairingInvite(text: offer.inviteText))
    #expect(invite.id == offer.id && invite.port == DeviceAccessLive.sshPort && invite.macName == "Test Mac")
    let opened = try mac.keyLines().filter { $0.hasSuffix(" kage-pairing-" + offer.id.uuidString.lowercased()) }
    #expect(opened.count == 1)
    #expect(opened.allSatisfy { $0.contains("command=\"'\(LiveMac.cliPath)' host gate --pairing ") })
    try await mac.client.cancelPairing(offer.id)
    #expect(try mac.keyLines() == [LiveMac.ownLine])
  }

  @Test func theLiveClientAddsTheDeviceWhoseCodeIsTypedWithKeysThatRunItsCLI() async throws {
    let mac = try LiveMac()
    defer { mac.remove() }
    let offer = try await mac.client.startPairing()
    let request = DevicePairingRequest(
      name: "Ada's iPhone", view: try DeviceGateHost.makeKey(), typing: try DeviceGateHost.makeKey())
    try DevicePairing(registry: mac.registry).receive(request, window: offer.id)
    let code = DevicePairingCode.code(pairingID: offer.id, view: request.view, typing: request.typing)
    let phone = try await mac.client.confirmPairing(offer.id, code)
    #expect(phone.name == "Ada's iPhone")
    #expect(try await mac.client.devices() == [phone])
    let lines = try mac.lines(with: phone)
    #expect(lines.count == 2)
    #expect(lines.allSatisfy { $0.contains("command=\"'\(LiveMac.cliPath)' host gate --device ") })
    #expect(try mac.keyLines().count == 3)
  }

  @Test func theLiveClientSweepsAnExpiredWindow() async throws {
    let mac = try LiveMac()
    defer { mac.remove() }
    try mac.leaveExpiredWindow()
    #expect(try mac.keyLines().count == 2)
    try await mac.client.sweepExpiredPairings()
    #expect(try mac.keyLines() == [LiveMac.ownLine])
  }

  @Test func theLiveClientOpensNoWindowWithRemoteLoginOff() async throws {
    let mac = try LiveMac(isRemoteLoginOn: false)
    defer { mac.remove() }
    await #expect(throws: DevicePairingProblem.remoteLoginOff) { _ = try await mac.client.startPairing() }
    #expect(mac.probedPorts.value == [22])
    #expect(try mac.keyLines() == [LiveMac.ownLine])
  }

  @Test func theAppsKeysRunTheBundledCLI() throws {
    let bundled = try #require(Bundle.main.resourceURL).appending(path: "bin/supacode").path(percentEncoded: false)
    #expect(DeviceAccessLive.app.cliPath == bundled)
    #expect(FileManager.default.isExecutableFile(atPath: DeviceAccessLive.app.cliPath))
  }

  @Test func theQRCodeCarriesTheInviteText() throws {
    let text = DevicePairingInvite(
      id: Self.offer.id, key: Data(repeating: 7, count: 32), macName: "Ada's Mac", user: "ada", port: 22,
      addresses: ["100.64.0.1"], hostKeys: [], expiresAt: Self.now
    ).text
    let image = try #require(DevicePairingQRCode.image(for: text))
    #expect(image.size.width == image.size.height)
    #expect(image.size.width >= 200)
    let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let detector = try #require(
      CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
    let found = detector.features(in: CIImage(cgImage: cgImage)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
    #expect(found == [text])
  }
}

private struct LiveMac {
  nonisolated static let cliPath = "/opt/kage test/bin/supacode"
  nonisolated static let ownLine = "ssh-ed25519 AAAAown own-key"
  nonisolated static let host = DevicePairingHost(
    macName: "Test Mac", user: "ada", port: DeviceAccessLive.sshPort, addresses: ["100.64.0.1"],
    hostKeys: ["ssh-ed25519 " + Data(repeating: 7, count: 51).base64EncodedString()])

  let registry: DeviceRegistry
  let client: DeviceAccessClient
  let probedPorts = LockIsolated<[Int]>([])
  private let home: URL

  init(isRemoteLoginOn: Bool = true) throws {
    home = FileManager.default.temporaryDirectory
      .appending(path: "kage-live-\(UUID().uuidString)", directoryHint: .isDirectory)
    registry = DeviceRegistry(paths: DevicePaths(home: home))
    client =
      DeviceAccessLive(
        home: home, cliPath: Self.cliPath, host: { Self.host },
        isRemoteLoginOn: { [probedPorts] port in
          probedPorts.withValue { $0.append(port) }
          return isRemoteLoginOn
        }
      ).client
    try FileManager.default.createDirectory(at: registry.paths.sshFolder, withIntermediateDirectories: true)
    try Data((Self.ownLine + "\n").utf8).write(to: registry.paths.authorizedKeys)
  }

  func remove() { try? FileManager.default.removeItem(at: home) }

  func leaveExpiredWindow() throws {
    var earlier = DevicePairing(registry: registry)
    earlier.now = { Date(timeIntervalSinceNow: -301) }
    earlier.isRemoteLoginOn = { _ in true }
    _ = try earlier.start(host: Self.host, cliPath: Self.cliPath)
  }

  func addDevice(_ name: String) throws -> PairedDevice {
    try registry.add(
      name: name, viewKey: DeviceGateHost.makeKey(), typingKey: DeviceGateHost.makeKey(), cliPath: Self.cliPath)
  }

  func record(_ device: PairedDevice, process: pid_t) throws {
    let identity = try #require(ProcessIdentity.of(process))
    let folder = registry.paths.connections(device.id)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONEncoder().encode([identity]).write(to: folder.appending(path: "gate-\(process).json"))
  }

  func keyLines() throws -> [String] {
    try String(contentsOf: registry.paths.authorizedKeys, encoding: .utf8).split(separator: "\n").map(String.init)
  }

  func lines(with device: PairedDevice) throws -> [String] {
    try keyLines().filter { $0.contains(device.id.uuidString.lowercased()) }
  }
}

private nonisolated final class AsyncGate: Sendable {
  private struct State {
    var isOpen = false
    var waiting: [CheckedContinuation<Void, Never>] = []
  }

  private let state = LockIsolated(State())

  func wait() async {
    await withCheckedContinuation { continuation in
      let isOpen = state.withValue { state in
        if !state.isOpen { state.waiting.append(continuation) }
        return state.isOpen
      }
      if isOpen { continuation.resume() }
    }
  }

  func open() {
    let waiting = state.withValue { state in
      state.isOpen = true
      defer { state.waiting = [] }
      return state.waiting
    }
    for continuation in waiting { continuation.resume() }
  }
}
