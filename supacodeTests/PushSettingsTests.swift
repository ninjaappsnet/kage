import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

@MainActor
struct PushSettingsTests {
  private let file = URL(filePath: "/tmp/AuthKey_ABC123DEFG.p8")
  private let key = PushSettings.Key(keyID: "ABC123DEFG", teamID: "TEAM123456")

  private struct Refused: LocalizedError { var errorDescription: String? { "Not a key." } }

  private func store(_ client: PushSettingsClient) -> TestStoreOf<PushSettingsFeature> {
    let store = TestStore(initialState: PushSettingsFeature.State()) {
      PushSettingsFeature()
    } withDependencies: {
      $0.pushSettingsClient = client
      $0.continuousClock = TestClock()
    }
    store.exhaustivity = .off
    return store
  }

  @Test(.dependencies) func aFileFromAppleBecomesTheKey() async {
    let added = LockIsolated<[String]>([])
    let settings = LockIsolated(PushSettings(key: nil, devices: []))
    let key = key
    let store = store(
      PushSettingsClient(
        load: { settings.value }, checkFile: { _ in },
        addKey: { file, keyID, teamID in
          added.setValue([file.lastPathComponent, keyID, teamID])
          settings.withValue { $0.key = key }
        }, removeKey: {}))
    await store.send(.task)
    await store.receive(\.loaded)
    await store.send(.fileChosen(.success(file)))
    await store.receive(\.fileChecked)
    #expect(store.state.draft?.keyID == "ABC123DEFG" && store.state.draft?.isComplete == false)
    await store.send(.addTapped)
    #expect(added.value.isEmpty)
    await store.send(.teamIDChanged(" team-123456-789"))
    #expect(store.state.draft?.teamID == "TEAM123456" && store.state.draft?.isComplete == true)
    store.state.$keyAnswer.withLock { $0 = PushKeyAnswer(refusal: "InvalidProviderToken", date: .now) }
    store.state.$refusals.withLock { $0[UUID()] = PushRefusals.Refusal(reason: "BadTopic", date: .now) }
    await store.send(.addTapped)
    await store.receive(\.added)
    await store.receive(\.loaded)
    #expect(added.value == ["AuthKey_ABC123DEFG.p8", "ABC123DEFG", "TEAM123456"])
    #expect(store.state.draft == nil && store.state.keyAnswer == nil)
    #expect(store.state.refusals == PushRefusals())
    #expect(store.state.settings?.key == key)
    await store.skipInFlightEffects()
  }

  @Test(.dependencies) func aFileThatIsNoKeySaysSo() async {
    let store = store(
      PushSettingsClient(
        load: { PushSettings(key: nil, devices: []) }, checkFile: { _ in throw Refused() },
        addKey: { _, _, _ in }, removeKey: {}))
    await store.send(.fileChosen(.success(file)))
    await store.receive(\.fileChecked)
    #expect(store.state.draft == nil && store.state.failure == "Not a key.")
  }

  @Test(.dependencies) func whatWentWrongStaysWhileSettingsRefresh() async {
    let settings = PushSettings(key: nil, devices: [])
    let store = store(
      PushSettingsClient(
        load: { settings }, checkFile: { _ in throw Refused() }, addKey: { _, _, _ in }, removeKey: {}))
    await store.send(.fileChosen(.success(file)))
    await store.receive(\.fileChecked)
    await store.send(.loaded(.success(settings)))
    #expect(store.state.failure == "Not a key.")
    await store.send(.loaded(.failure(Refused())))
    await store.send(.loaded(.success(settings)))
    #expect(store.state.failure == "Not a key.")
  }

  @Test(.dependencies) func aFailureStaysBesideTheFields() async {
    let store = store(
      PushSettingsClient(
        load: { PushSettings(key: nil, devices: []) }, checkFile: { _ in },
        addKey: { _, _, _ in throw Refused() }, removeKey: {}))
    await store.send(.fileChosen(.success(file)))
    await store.receive(\.fileChecked)
    await store.send(.teamIDChanged("TEAM123456"))
    await store.send(.addTapped)
    await store.receive(\.added)
    #expect(store.state.draft?.failure == "Not a key." && store.state.draft?.isAdding == false)
  }

  @Test(.dependencies) func removingAsksFirst() async {
    let removed = LockIsolated(0)
    let key = key
    let store = store(
      PushSettingsClient(
        load: { PushSettings(key: key, devices: []) }, checkFile: { _ in }, addKey: { _, _, _ in },
        removeKey: { removed.withValue { $0 += 1 } }))
    await store.send(.removeKeyTapped)
    #expect(store.state.alert == .removePushKey && removed.value == 0)
    await store.send(.alert(.presented(.confirmRemoveKey)))
    await store.receive(\.removed)
    #expect(removed.value == 1)
    await store.skipInFlightEffects()
  }

  @Test func everyStateHasItsWords() {
    let (english, zone) = (Locale(identifier: "en_US"), TimeZone.gmt)
    func text(_ answer: PushKeyAnswer?) -> String { PushSettingsText.key(answer, locale: english, timeZone: zone) }
    #expect(text(nil) == "Not used yet. The first notification shows whether Apple takes it.")
    #expect(text(PushKeyAnswer(date: PushBench.start)).hasPrefix("Works. Apple last took it on Jan 15, 2027"))
    let refused = text(PushKeyAnswer(refusal: "InvalidProviderToken", date: PushBench.start))
    #expect(refused.hasPrefix("Apple refused it on Jan 15, 2027") && refused.contains("the team ID"))
    #expect(text(PushKeyAnswer(refusal: "Other", date: PushBench.start)).hasSuffix("Other."))
    let devices = [PushSettings.Device.Status.getsThem, .turnedOff, .ended(reason: "Unregistered")]
    #expect(Set(devices.map { PushSettingsText.device($0) }).count == 3)
    #expect(PushSettingsText.device(.getsThem) == "Gets notifications")
    #expect(PushSettingsText.device(.ended(reason: "Unregistered")).contains("Unregistered"))
  }

  @Test(.dependencies) func aRefusedNotificationIsSaidInWords() {
    let (english, zone) = (Locale(identifier: "en_US"), TimeZone.gmt)
    let refused = PushBench.start.addingTimeInterval(60)
    func key(_ answer: PushKeyAnswer?) -> String {
      PushSettingsText.key(answer, lastRefusal: refused, locale: english, timeZone: zone)
    }
    for answer in [nil, PushKeyAnswer(date: PushBench.start), PushKeyAnswer(date: refused)] {
      #expect(!key(answer).contains("Works") && key(answer).contains("below"))
    }
    #expect(key(PushKeyAnswer(date: refused.addingTimeInterval(1))).hasPrefix("Works."))
    #expect(key(PushKeyAnswer(refusal: "InvalidProviderToken", date: PushBench.start)).contains("the team ID"))
    for (reason, words) in [
      ("BadTopic", "may not send to the Kage app"), ("TopicDisallowed", "may not send to the Kage app"),
      ("PayloadTooLarge", "too large"), ("Forbidden", "doesn't allow it"), ("BadPriority", "newer version of Kage"),
    ] {
      let refusal = PushRefusals.Refusal(reason: reason, date: refused)
      let text = PushSettingsText.device(.getsThem, refusal, locale: english, timeZone: zone)
      #expect(text.hasPrefix("Apple refused a notification on Jan 15, 2027"), "\(text)")
      #expect(text.contains(words) && text.contains("(\(reason))"), "\(text)")
    }
  }

  @Test(.dependencies) func onlyADeviceThatWantsThemShowsARefusal() {
    let devices = [PushSettings.Device.Status.getsThem, .turnedOff, .ended(reason: "Unregistered")]
      .map { PushSettings.Device(id: UUID(), name: "Phone", status: $0) }
    var state = PushSettingsFeature.State()
    state.settings = PushSettings(key: key, devices: devices)
    for (index, device) in devices.enumerated() {
      let date = PushBench.start.addingTimeInterval(Double(index))
      state.$refusals.withLock { $0[device.id] = PushRefusals.Refusal(reason: "BadTopic", date: date) }
    }
    #expect(devices.map { state.refusal(of: $0) != nil } == [true, false, false])
    #expect(state.lastRefusal == PushBench.start)
  }

  @Test func aDeviceSaysWhetherItGetsThem() throws {
    let phone = PushPhone()
    var device = try phone.device(phone.registration())
    #expect(PushSettings.Device(device).status == .getsThem)
    device.push = nil
    #expect(PushSettings.Device(device).status == .turnedOff)
    device.pushEnd = DevicePushEnd(reason: "Unregistered", date: PushBench.start)
    #expect(PushSettings.Device(device).status == .ended(reason: "Unregistered"))
  }
}
