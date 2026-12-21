import Dependencies
import DependenciesTestSupport
import Foundation
import Sharing
import Testing

@testable import supacode

/// One test for each guard of `formal/ios-push/Push.tla` that the outbox has to keep, then every order up to a bound.
@MainActor
@Suite(.serialized)
struct PushOutboxTests {
  let phone = PushPhone()
  let other = PushPhone()
  let bench: PushBench

  init() throws { bench = try PushBench(phone) }

  private func answer(after seconds: Double, _ reply: ApplePushReply? = PushBench.taken) {
    let clock = bench.clock
    bench.reply.setValue { _, _ in
      try? await clock.sleep(for: .seconds(seconds))
      return reply
    }
  }

  private func texts(_ phone: PushPhone? = nil) throws -> [String] {
    try bench.messages(phone ?? self.phone).map(\.text)
  }

  private static let asked = "Which colour? (Red · Green)"

  // MARK: - The guards.

  @Test(.dependencies) func storedFirst() async throws {
    answer(after: 60)
    let clock = bench.clock
    bench.answer.setValue { _ in
      try? await clock.sleep(for: .seconds(1))
      return "Painted."
    }
    await bench.say(.claude(.done))
    #expect(bench.saved.count == 1 && bench.sent.value.isEmpty)
    bench.launch()
    await bench.settle()
    #expect(try texts() == ["Finished"])
  }

  @Test(.dependencies) func keptUntilAnswered() async throws {
    answer(after: 5)
    await bench.say(.question)
    #expect(bench.sent.value.count == 1)
    #expect(bench.saved.first?.waiting.map(\.device) == [phone.id])
    await bench.pass(5)
    #expect(bench.saved.isEmpty)
  }

  @Test(.dependencies) func oneId() async throws {
    bench.devices.append(try other.device(other.registration()))
    bench.answers(nil, nil, nil, nil)
    await bench.say(.question)
    await bench.pass(15)
    await bench.pass(30)
    #expect(bench.sent.value.count == 6)
    #expect(Set(bench.sent.value.map(\.collapseID)).count == 1)
    #expect(Set(bench.sent.value.map(\.expiresAt)) == [PushBench.start.addingTimeInterval(3600)])
  }

  @Test(.dependencies) func idStored() async throws {
    bench.answers(nil)
    await bench.say(.question)
    await bench.pass(3)
    bench.launch()
    await bench.settle()
    #expect(bench.sent.value.count == 2)
    #expect(Set(bench.sent.value.map(\.collapseID)).count == 1)
    #expect(bench.sent.value.last?.expiresAt == PushBench.start.addingTimeInterval(3600))
  }

  @Test(.dependencies) func readAtSend() async throws {
    bench.devices.append(try other.device(other.registration()))
    bench.answers(nil, nil)
    await bench.say(.question)
    #expect(bench.sent.value.count == 2)
    bench.devices.removeAll { $0.id == phone.id }
    bench.change(other, nil)
    await bench.pass(60)
    #expect(bench.sent.value.count == 2)
    var renewed = other
    renewed.token = PushPhone().token
    bench.change(other, renewed.registration(keyID: try #require(bench.saved.first?.waiting.first?.keyID)))
    await bench.pass(120)
    #expect(bench.sent.value.count == 3)
    #expect(bench.sent.value.last?.token == renewed.token)
    #expect(bench.saved.isEmpty)
  }

  @Test(.dependencies) func ageAtSend() async throws {
    bench.reply.setValue { _, _ in nil }
    await bench.say(.question)
    await bench.pass(599)
    let count = bench.sent.value.count
    #expect(count == 8)
    await bench.pass(60)
    #expect(bench.sent.value.count == count)
    #expect(bench.saved.isEmpty && bench.center.entries.isEmpty)
  }

  @Test(.dependencies) func countsSleep() async throws {
    bench.reply.setValue { _, _ in nil }
    await bench.say(.question)
    #expect(bench.sent.value.count == 1)
    bench.asleep.setValue(600)
    bench.center.woke()
    await bench.settle()
    #expect(bench.sent.value.count == 1 && bench.saved.isEmpty)
    await bench.say(.claude(.working), .question)
    bench.asleep.setValue(0)
    bench.center.woke()
    await bench.settle()
    #expect(bench.sent.value.count == 2 && bench.saved.isEmpty)
  }

  @Test(.dependencies) func inOrder() async throws {
    let clock = bench.clock
    bench.answer.setValue { _ in
      try? await clock.sleep(for: .seconds(1))
      return "Painted."
    }
    await bench.say(.claude(.done))
    #expect(bench.sent.value.isEmpty)
    await bench.say(.question)
    #expect(try texts() == ["Finished", Self.asked])
    await bench.pass(5)
    #expect(bench.sent.value.count == 2)
  }

  @Test(.dependencies) func endStored() async throws {
    await bench.say(.question)
    #expect(bench.saved.isEmpty)
    bench.launch()
    await bench.pass(600)
    #expect(bench.sent.value.count == 1)
  }

  @Test(.dependencies) func eachDevice() async throws {
    bench.devices.append(try other.device(other.registration()))
    let first = phone.id
    bench.reply.setValue { request, _ in request.delivery.device == first ? PushBench.taken : nil }
    await bench.say(.question)
    #expect(bench.saved.first?.waiting.map(\.device) == [other.id])
    await bench.pass(15)
    #expect(bench.sent.value.filter { $0.delivery.device == phone.id }.count == 1)
    #expect(bench.sent.value.filter { $0.delivery.device == other.id }.count == 2)
  }

  @Test(.dependencies) func lateCounts() async throws {
    answer(after: 35)
    await bench.say(.question)
    await bench.pass(34)
    #expect(bench.sent.value.count == 1 && bench.saved.count == 1)
    await bench.pass(1)
    #expect(bench.saved.isEmpty)
    await bench.pass(600)
    #expect(bench.sent.value.count == 1)
  }

  @Test(.dependencies) func goneStored() async throws {
    bench.answers(ApplePushReply(status: 410, reason: "Unregistered"))
    await bench.say(.question)
    #expect(bench.devices.first?.push == nil)
    #expect(bench.devices.first?.pushEnd == DevicePushEnd(reason: "Unregistered", date: PushBench.start))
    bench.launch()
    await bench.say(.claude(.working), .permission)
    await bench.pass(600)
    #expect(bench.sent.value.count == 1)
  }

  @Test(.dependencies) func goneFirst() async throws {
    let clock = bench.clock
    bench.reply.setValue { _, _ in
      try? await clock.sleep(for: .seconds(1))
      return ApplePushReply(status: 410, reason: "Unregistered")
    }
    await bench.say(.question)
    bench.isLocked = true
    await bench.pass(1.5)
    #expect(bench.devices.first?.push != nil)
    await bench.say(.claude(.working), .permission)
    bench.isLocked = false
    await bench.pass(0.2)
    #expect(bench.devices.first?.push == nil)
    await bench.pass(60)
    #expect(bench.sent.value.count == 1)
  }

  @Test(.dependencies) func goneKept() async throws {
    let clock = bench.clock
    bench.reply.setValue { _, _ in
      try? await clock.sleep(for: .seconds(1))
      return ApplePushReply(status: 410, reason: "Unregistered")
    }
    await bench.say(.question)
    bench.isLocked = true
    await bench.pass(1.5)
    bench.launch()
    bench.isLocked = false
    await bench.pass(60)
    #expect(bench.sent.value.count == 1)
    #expect(bench.devices.first?.push == nil)
  }

  @Test(.dependencies) func aDeviceThatIsOffIsNotAskedAboutAgainAndAgain() async throws {
    let registration = try #require(bench.devices.first?.push)
    bench.answer.setValue { _ in nil }
    let clock = bench.clock
    bench.reply.setValue { _, _ in
      try? await clock.sleep(for: .seconds(1))
      return nil
    }
    bench.isLocked = true
    await bench.say(.claude(.done), .claude(.working), .claude(.error, nil, "API Error"))
    bench.change(phone, nil)
    bench.isLocked = false
    await bench.pass(0.2)
    #expect(bench.saved.count == 2)
    let looked = bench.timesLooked
    for _ in 0..<10 { await bench.say(.claude(.working), .claude(.idle)) }
    #expect(bench.timesLooked == looked)
    bench.change(phone, registration)
    bench.answers()
    await bench.pass(60)
    #expect(try texts() == ["Finished", "API Error"])
    #expect(bench.saved.isEmpty)
  }

  @Test(.dependencies) func aNewEventTakesTheOlderOneAlong() async throws {
    let registration = try #require(bench.devices.first?.push)
    bench.answer.setValue { _ in nil }
    bench.isLocked = true
    await bench.say(.claude(.done))
    bench.change(phone, nil)
    bench.isLocked = false
    await bench.pass(0.2)
    #expect(bench.sent.value.isEmpty && bench.saved.count == 1)
    bench.change(phone, registration)
    await bench.say(.claude(.working), .claude(.error, nil, "API Error"))
    #expect(try texts() == ["Finished", "API Error"])
  }

  @Test(.dependencies, arguments: ["Unregistered", "SomethingNew", nil])
  func every410EndsTheRegistrationItWasSentForAndNoOther(_ reason: String?) async throws {
    bench.devices.append(try other.device(other.registration()))
    let ended = phone.token
    bench.reply.setValue { request, _ in
      request.token == ended ? ApplePushReply(status: 410, reason: reason) : PushBench.taken
    }
    await bench.say(.question)
    #expect(bench.devices.map { $0.push?.token } == [nil, other.token])
    #expect(bench.devices.map(\.pushEnd) == [DevicePushEnd(reason: reason ?? "410", date: PushBench.start), nil])
    await bench.say(.claude(.working), .permission)
    await bench.pass(600)
    #expect(bench.sent.value.filter { $0.token == ended }.count == 1)
    #expect(bench.sent.value.filter { $0.token == other.token }.count == 2)
  }

  @Test(.dependencies, arguments: ["Unregistered", "SomethingNew", nil])
  func goneNamesRegistration(_ reason: String?) async throws {
    answer(after: 5, ApplePushReply(status: 410, reason: reason))
    await bench.say(.question)
    var renewed = phone
    renewed.token = PushPhone().token
    let keyID = try #require(bench.devices.first?.push?.keyID)
    bench.change(phone, renewed.registration(keyID: keyID))
    bench.answers()
    await bench.pass(5)
    #expect(bench.devices.first?.push?.token == renewed.token)
    #expect(bench.devices.first?.pushEnd == nil)
    await bench.pass(15)
    #expect(bench.sent.value.map(\.token) == [phone.token, renewed.token])
    #expect(bench.saved.isEmpty)
  }

  @Test(.dependencies) func stopsWaiting() async throws {
    answer(after: 3600)
    await bench.say(.question)
    await bench.pass(29)
    #expect(bench.sent.value.count == 1)
    await bench.pass(16)
    #expect(bench.sent.value.count == 2)
  }

  @Test(.dependencies) func resumed() async throws {
    bench.answers(nil)
    await bench.say(.question)
    let file = bench.saved
    #expect(file.count == 1)
    await bench.pass(5)
    bench.launch()
    await bench.settle()
    #expect(try texts() == [Self.asked, Self.asked])
    #expect(bench.saved.isEmpty)
    bench.saved = file
    bench.asleep.setValue(600)
    bench.launch()
    await bench.settle()
    #expect(bench.sent.value.count == 2 && bench.saved.isEmpty)
  }

  @Test(
    .dependencies, arguments: [.question, .permission] as [ProgramStatusReport],
    [.claude(.working), .claude(.idle), .claude(.done)] as [ProgramStatusReport])
  func answerEndsIt(_ asked: ProgramStatusReport, _ answer: ProgramStatusReport) async throws {
    bench.reply.setValue { _, _ in nil }
    await bench.say(asked)
    #expect(bench.saved.count == 1)
    let text = try #require(try texts().first)
    await bench.say(answer)
    #expect(!bench.saved.contains { [.question, .permission].contains($0.kind) })
    await bench.pass(120)
    #expect(try texts().filter { $0 == text }.count == 1)
  }

  @Test(.dependencies) func aFinishedTurnGoesOutWhateverFollows() async throws {
    bench.answers(nil, nil)
    await bench.say(.claude(.done), .claude(.working), .claude(.error, nil, "API Error"), .claude(.idle))
    #expect(bench.saved.map(\.kind) == [.finished, .failed])
    await bench.pass(15)
    #expect(try texts() == ["The answer", "API Error", "The answer", "API Error"])
  }

  /// The names the model is checked with have a test each, here or in `PushEventTests`.
  @Test func everyGuardOfTheModelHasATestOfItsName() throws {
    let folder = URL(filePath: #filePath).deletingLastPathComponent()
    let model = folder.deletingLastPathComponent().appending(path: "formal/ios-push/Push.cfg")
    let line = try String(contentsOf: model, encoding: .utf8).split(separator: "\n").first { $0.contains("Guards =") }
    let guards = try #require(line).matches(of: /"(\w+)"/).map { String($0.1) }
    #expect(guards.count == 27)
    let tests = try ["PushOutboxTests.swift", "PushEventTests.swift"]
      .map { try String(contentsOf: folder.appending(path: $0), encoding: .utf8) }.joined()
    for name in guards { #expect(tests.contains("func \(name)("), "\(name)") }
  }

  // MARK: - When it is sent again.

  @Test(.dependencies) func thePausesGrow() async throws {
    bench.reply.setValue { _, _ in nil }
    await bench.say(.question)
    for (pause, count) in [
      (14.9, 1), (0.1, 2), (29.9, 2), (0.1, 3), (59.9, 3), (0.1, 4), (119.9, 4), (0.1, 5), (120, 6),
    ] {
      await bench.pass(pause)
      #expect(bench.sent.value.count == count, "\(pause)")
    }
  }

  @Test(.dependencies) func applesTimeIsKept() async throws {
    bench.answers(ApplePushReply(status: 429, reason: "TooManyRequests", retryAfter: "100"))
    await bench.say(.question)
    bench.center.woke()
    await bench.pass(99)
    #expect(bench.sent.value.count == 1)
    await bench.pass(1)
    #expect(bench.sent.value.count == 2)
  }

  @Test(.dependencies, arguments: ["0", "Fri, 15 Jan 2027 07:59:00 GMT"])
  func reachedIsNone(_ wait: String) async throws {
    let later = ApplePushReply(status: 429, reason: "TooManyRequests", retryAfter: wait)
    bench.answers(later, later, later, later)
    await bench.say(.question)
    #expect(bench.sent.value.count == 1)
    for (pause, count) in [
      (14.9, 1), (0.1, 2), (29.9, 2), (0.1, 3), (59.9, 3), (0.1, 4), (119.9, 4), (0.1, 5), (120, 5),
    ] {
      await bench.pass(pause)
      #expect(bench.sent.value.count == count, "\(wait) \(pause)")
    }
  }

  @Test(.dependencies) func wakingEndsThePauseAfterATimeAlreadyReached() async throws {
    bench.answers(ApplePushReply(status: 429, reason: "TooManyRequests", retryAfter: "0"))
    await bench.say(.question)
    await bench.pass(1)
    #expect(bench.sent.value.count == 1)
    bench.center.woke()
    await bench.settle()
    #expect(bench.sent.value.count == 2)
  }

  @Test(.dependencies, arguments: ["IdleTimeout", "SomethingNew", nil])
  func aRefusalThatMayPassIsNoEnd(_ reason: String?) async throws {
    @Shared(.pushRefusals) var refusals
    bench.answers(ApplePushReply(status: 400, reason: reason), ApplePushReply(status: 400, reason: reason))
    await bench.say(.question)
    #expect(bench.saved.count == 1)
    await bench.pass(45)
    #expect(try texts() == [Self.asked, Self.asked, Self.asked])
    #expect(bench.saved.isEmpty && refusals == PushRefusals())
  }

  @Test(.dependencies) func aWaitingEventOutlivesKageInTheRealFile() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try DeviceRegistry(paths: host.paths).changePush(.register(phone.address()), of: device.id)
    bench.launch(storage: .live(home: host.paths.home))
    bench.answers(nil)
    await bench.say(.question)
    #expect(bench.sent.value.count == 1)
    bench.launch(storage: .live(home: host.paths.home))
    await bench.settle()
    #expect(bench.sent.value.count == 2 && Set(bench.sent.value.map(\.collapseID)).count == 1)
    bench.launch(storage: .live(home: host.paths.home))
    await bench.pass(600)
    #expect(bench.sent.value.count == 2)
  }

  @Test(.dependencies) func wakingAndTheNetworkDoNotWait() async throws {
    bench.answers(nil)
    await bench.say(.question)
    await bench.pass(1)
    bench.center.woke()
    await bench.settle()
    #expect(bench.sent.value.count == 2)
  }

  @Test(.dependencies) func aBusyLockIsTriedAgainSoon() async throws {
    bench.isLocked = true
    await bench.say(.question)
    #expect(bench.sent.value.isEmpty)
    bench.isLocked = false
    await bench.pass(0.2)
    #expect(bench.sent.value.count == 1)
  }

  // MARK: - The key of the device and the words.

  @Test(.dependencies) func aDeviceWithANewKeyGetsTheWordsSealedAgain() async throws {
    bench.answers(nil)
    await bench.say(.question)
    let old = try #require(bench.saved.first?.waiting.first?.body)
    var renewed = phone
    renewed.privateKey = PushPhone().privateKey
    bench.change(phone, renewed.registration())
    await bench.pass(15)
    let request = try #require(bench.sent.value.last)
    #expect(request.body != old)
    #expect(throws: (any Error).self) { try phone.open(request.body) }
    #expect(try renewed.open(request.body).text == Self.asked)
  }

  @Test(.dependencies, arguments: DevicePushKind.allCases)
  func afterARestartANewKeyGetsTheKindAlone(_ kind: DevicePushKind) async throws {
    bench.reply.setValue { _, _ in nil }
    let reports: [DevicePushKind: ProgramStatusReport] = [
      .question: .question, .permission: .permission, .finished: .claude(.done),
      .failed: .claude(.error, nil, "API Error"),
    ]
    await bench.say(try #require(reports[kind]))
    var renewed = phone
    renewed.privateKey = PushPhone().privateKey
    bench.change(phone, renewed.registration())
    bench.launch()
    await bench.settle()
    let message = try renewed.open(try #require(bench.sent.value.last).body)
    #expect(message == DevicePushMessage(kind: kind, tab: bench.tab.id, title: "Claude", text: kind.summary))
  }

  @Test(.dependencies) func theFileHoldsNoWordNoTokenAndNoKey() async throws {
    bench.reply.setValue { _, _ in nil }
    await bench.say(.question)
    let file = try JSONEncoder().encode(bench.saved)
    #expect(!HomeFiles.holds(file, phone.token) && !HomeFiles.holds(file, phone.publicKey))
    #expect(!HomeFiles.holds(file, Data("Which colour".utf8)) && !HomeFiles.holds(file, Data("colours".utf8)))
    #expect(file.range(of: Data(bench.tab.id.uuidString.utf8)) != nil)
  }

  @Test(.dependencies) func withoutADeviceNothingIsWritten() async throws {
    bench.change(phone, nil)
    await bench.say(.question, .claude(.done))
    #expect(bench.saved.isEmpty && bench.sent.value.isEmpty)
    #expect(bench.keyReads.value == 0)
  }

  // MARK: - Apple's key.

  @Test(.dependencies) func withoutAKeyTheEventWaitsForOne() async throws {
    let key = bench.key.value
    bench.key.setValue(nil)
    await bench.say(.question)
    await bench.pass(60)
    #expect(bench.sent.value.isEmpty && bench.saved.count == 1)
    bench.key.setValue(key)
    bench.center.keyChanged()
    await bench.settle()
    #expect(try texts() == [Self.asked])
  }

  @Test(.dependencies) func oneTokenServesForFiftyMinutes() async throws {
    await bench.say(.question)
    bench.asleep.setValue(49 * 60)
    await bench.say(.claude(.working), .question)
    #expect(Set(bench.tokens.value.map(\.text)).count == 1 && bench.keyReads.value == 1)
    bench.asleep.setValue(50 * 60)
    await bench.say(.claude(.working), .question)
    #expect(Set(bench.tokens.value.map(\.text)).count == 2 && bench.sent.value.count == 3)
  }

  @Test(.dependencies) func anOldTokenIsMadeAnew() async throws {
    bench.answers(ApplePushReply(status: 403, reason: "ExpiredProviderToken"))
    await bench.say(.question)
    await bench.pass(15)
    #expect(bench.sent.value.count == 2 && bench.saved.isEmpty)
    #expect(Set(bench.tokens.value.map(\.text)).count == 2)
  }

  @Test(.dependencies) func whatAppleSaysAboutTheKeyIsKept() async throws {
    @Shared(.pushKeyAnswer) var answer
    bench.answers(ApplePushReply(status: 403, reason: "InvalidProviderToken"))
    await bench.say(.question)
    #expect(answer == PushKeyAnswer(refusal: "InvalidProviderToken", date: PushBench.start))
    await bench.pass(15)
    #expect(answer == PushKeyAnswer(date: PushBench.start.addingTimeInterval(15)))
    #expect(bench.logged == [])
  }

  @Test(.dependencies) func whatAppleRefusesForGoodIsKeptForTheDevice() async throws {
    @Shared(.pushKeyAnswer) var answer
    @Shared(.pushRefusals) var refusals
    let first = phone.id
    bench.devices.append(try other.device(other.registration()))
    bench.reply.setValue { request, _ in
      request.delivery.device == first ? ApplePushReply(status: 400, reason: "BadTopic") : PushBench.taken
    }
    await bench.say(.question)
    #expect(bench.logged == ["Apple refused a notification: BadTopic"])
    #expect(bench.saved.isEmpty && bench.sent.value.count == 2)
    #expect(answer == PushKeyAnswer(date: PushBench.start))
    #expect(refusals.byDevice == [first: PushRefusals.Refusal(reason: "BadTopic", date: PushBench.start)])
    var settings = PushSettingsFeature.State()
    settings.settings = PushSettings(devices: bench.devices.map(PushSettings.Device.init))
    func shown() -> [String] {
      (settings.settings?.devices ?? []).map { PushSettingsText.device($0.status, settings.refusal(of: $0)) }
    }
    #expect(shown().first?.contains("(BadTopic)") == true && shown().last == "Gets notifications")
    bench.answers()
    await bench.say(.claude(.working), .question)
    #expect(refusals == PushRefusals())
    #expect(shown() == ["Gets notifications", "Gets notifications"])
  }

  @Test func theAnswerAboutTheKeyKeepsItsForm() {
    for answer in [
      PushKeyAnswer(date: PushBench.start), PushKeyAnswer(refusal: "InvalidProviderToken", date: PushBench.start),
    ] {
      #expect(PushKeyAnswer(rawValue: answer.rawValue) == answer)
    }
    #expect(PushKeyAnswer(rawValue: "") == nil)
    var refusals = PushRefusals()
    #expect(PushRefusals(rawValue: refusals.rawValue) == refusals)
    refusals[phone.id] = PushRefusals.Refusal(reason: "BadTopic", date: PushBench.start)
    refusals[other.id] = PushRefusals.Refusal(reason: "PayloadTooLarge", date: PushBench.start)
    #expect(PushRefusals(rawValue: refusals.rawValue).byDevice == refusals.byDevice && refusals.byDevice.count == 2)
    #expect(PushRefusals(rawValue: "x, 1 2 3,").byDevice.isEmpty)
  }

  // MARK: - Every order.

  @Test(.timeLimit(.minutes(5)))
  func everyOrderKeepsThePromises() async throws {
    for (news, mishaps, devices) in [(2, 1, 1), (1, 2, 2)] {
      let (states, problem) = try await PushOutboxExplorer.run(news: news, mishaps: mishaps, devices: devices)
      #expect(problem == nil)
      #expect(states > 5_000, "\(states)")
    }
  }

  @Test(.timeLimit(.minutes(5)))
  func longWalksKeepThePromises() async throws {
    for seed in 0..<2_000 {
      let problem = try PushOutboxExplorer.walk(seed: UInt64(seed), steps: 40)
      #expect(problem == nil, "seed \(seed)")
      await Task.yield()
    }
  }
}

extension PushOutboxTests {
  private func twoRecordsOfOnePhone(in host: DeviceGateHost) throws -> (old: PairedDevice, new: PairedDevice) {
    (try host.addDevice(name: "Phone"), try host.addDevice(name: "Phone"))
  }

  private var samePhoneWithNewKeys: PushPhone {
    var again = PushPhone()
    again.token = phone.token
    return again
  }

  @Test(.dependencies) func takesOver() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let (old, new) = try twoRecordsOfOnePhone(in: host)
    let registry = DeviceRegistry(paths: host.paths)
    try registry.changePush(.register(phone.address()), of: old.id)
    try registry.changePush(.register(samePhoneWithNewKeys.address()), of: new.id)
    bench.launch(storage: .live(home: host.paths.home))
    await bench.say(.question)
    #expect(bench.sent.value.map(\.delivery.device) == [new.id], "one event reached the phone twice")

    try registry.changePush(.register(phone.address()), of: old.id)
    await bench.say(.claude(.working), .permission)
    #expect(bench.sent.value.map(\.delivery.device) == [new.id, old.id])
  }

  @Test(.dependencies) func keptWithOldRecord() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let (old, new) = try twoRecordsOfOnePhone(in: host)
    let registry = DeviceRegistry(paths: host.paths)
    try registry.changePush(.register(phone.address()), of: old.id)
    bench.launch(storage: .live(home: host.paths.home))
    bench.answers(nil)
    await bench.say(.question)
    #expect(bench.sent.value.map(\.delivery.device) == [old.id])

    try registry.changePush(.register(samePhoneWithNewKeys.address()), of: new.id)
    await bench.pass(120)
    #expect(bench.sent.value.map(\.delivery.device) == [old.id], "sent again through the record that lost the token")

    try registry.changePush(.register(phone.address()), of: old.id)
    await bench.pass(120)
    #expect(bench.sent.value.count > 1)
    #expect(bench.sent.value.allSatisfy { $0.delivery.device == old.id }, "handed to the record that took it over")
  }
}
