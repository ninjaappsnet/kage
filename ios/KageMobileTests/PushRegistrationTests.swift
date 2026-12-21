import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct PushRegistrationTests {
  struct Bench {
    let phone: TypingPhone
    let studio: PushRecord
    let mini: PushRecord
  }

  static func phone(told token: Data?, _ environment: DevicePushEnvironment = .development) throws -> Bench {
    let push = PushBench()
    let phone = try TypingPhone(push: push)
    let studio = try push.stored(phone.studio, told: token, environment, in: phone.list)
    let mini = try push.stored(phone.mini, told: token, environment, in: phone.list)
    return Bench(phone: phone, studio: studio, mini: mini)
  }

  static func registered(_ request: DeviceGateRequest?) -> Data? {
    guard case .push(.register(let address)) = request else { return nil }
    return address.token
  }

  @Test(.timeLimit(.minutes(2)))
  func aNewTokenFromAppleRegistersAgainWithEveryMacWhoseNotificationsAreOnOneAfterTheOther() async throws {
    let bench = try Self.phone(told: .token(1))
    let (phone, studio, mini) = (bench.phone, bench.studio, bench.mini)
    await phone.arrive()
    #expect(phone.push.tokensAsked == 1, "a launch with notifications on asks Apple for the token")
    await phone.push(.tokenArrived(.token(2)))
    await phone.type(.used)
    await phone.after { phone.typing.accept() }
    #expect(phone.requests == [phone.register(.token(2), key: studio)].compactMap(\.self))
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(Array(phone.requests.dropFirst()) == [phone.register(.token(2), key: mini)].compactMap(\.self))
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }

    let told = PushTold(token: .token(2), environment: .development)
    #expect(try phone.pushRecords.record(for: phone.studio.id)?.told == told)
    #expect(try phone.pushRecords.record(for: phone.mini.id)?.told == told)
    #expect(phone.biometrics.asked == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func theTokenAMacWasAlreadyToldRegistersWithNoMac() async throws {
    let phone = try Self.phone(told: .token(1)).phone
    await phone.arrive()
    await phone.push(.tokenArrived(.token(1)))
    await phone.waitForConnections(.seconds(30))
    #expect(phone.requests == [])
  }

  @Test(.timeLimit(.minutes(2)))
  func theSameTokenOfTheOtherEnvironmentRegistersAgainAndSaysWhichOneItIs() async throws {
    let bench = try Self.phone(told: .token(1), .development)
    let (phone, studio) = (bench.phone, bench.studio)
    phone.push.environment(.production)
    await phone.arrive()
    await phone.push(.tokenArrived(.token(1)))
    await phone.type(.used)
    await phone.after { phone.typing.accept() }
    #expect(phone.requests.first == phone.register(.token(1), .production, key: studio))
  }

  @Test(.timeLimit(.minutes(2)))
  func noTokenIsAskedForWhileNoMacHasNotificationsOn() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    #expect(phone.push.tokensAsked == 0)
    await phone.push(.tokenArrived(.token(3)))
    #expect(phone.requests == [])
  }

  @Test(.timeLimit(.minutes(2)))
  func registeringAgainWaitsWhileTypingIsLockedAndNeverAsksForAFaceIDOfItsOwn() async throws {
    let bench = try Self.phone(told: .token(1))
    let (phone, studio) = (bench.phone, bench.studio)
    await phone.arrive()
    await phone.show(.first)
    await phone.type(.lockTapped)
    await phone.push(.tokenArrived(.token(2)))
    await phone.waitForConnections(.seconds(2))
    #expect(phone.requests == [])
    #expect(phone.biometrics.asked == 1)

    await phone.giveTypingItsOwnFaceID()
    await phone.letTypingConnect()
    #expect(phone.requests.first == phone.register(.token(2), key: studio))
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacThatCantBeReachedIsAskedOnceAgainEachTimeItsConnectionComesBack() async throws {
    let bench = try Self.phone(told: .token(1))
    let (phone, studio) = (bench.phone, bench.studio)
    await phone.arrive()
    await phone.push(.tokenArrived(.token(2)))
    await phone.type(.used)
    await phone.after { phone.typing.accept() }
    await phone.after { phone.typing.answerRun(.failure(KageSSHError.unreachable)) }
    await phone.letTypingConnect()
    if phone.typing.runsInFlight > 0 { await phone.after { phone.typing.answerRun(.success(.carriedOut)) } }
    await phone.waitForConnections(.seconds(30))
    let studioAsked = phone.requests.filter { $0 == phone.register(.token(2), key: studio) }.count
    #expect(studioAsked == 1, "asked again without a new connection")
    #expect(try phone.pushRecords.record(for: phone.studio.id)?.told?.token == .token(1))

    await phone.after { phone.view(phone.studio).end() }
    await phone.viewReturns(studio: .studio())
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(phone.requests.filter { $0 == phone.register(.token(2), key: studio) }.count == 2)
    #expect(Self.registered(phone.requests.last) == .token(2))
  }

  @Test(.timeLimit(.minutes(2)))
  func registeringAgainWaitsForTheNextTouchAndNeverPutsOffTypingsLock() async throws {
    let bench = try Self.phone(told: .token(1))
    let (phone, studio) = (bench.phone, bench.studio)
    await phone.arrive()
    let lastUse = phone.state.projects.typing.lastUse
    phone.suspend(for: .seconds(60))
    await phone.push(.tokenArrived(.token(2)))
    await phone.waitForConnections(.seconds(2))
    #expect(phone.requests == [], "registered while nobody touched the device")
    #expect(phone.state.projects.typing.lastUse == lastUse, "putting off typing's lock")

    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(phone.requests.first == phone.register(.token(2), key: studio))
  }

  @Test(.timeLimit(.minutes(2)))
  func registeringAgainNeverAsksForTypingsFaceIDOnceItsFiveMinutesAreOver() async throws {
    let phone = try Self.phone(told: .token(1)).phone
    await phone.arrive()
    phone.suspend(for: .seconds(6 * 60))
    await phone.push(.tokenArrived(.token(2)))
    await phone.type(.used)
    await phone.waitForConnections(.seconds(2))
    #expect(phone.requests == [])
    #expect(phone.biometrics.asked == 1, "asked for a Face ID by itself")
    #expect(phone.state.projects.typing.lock == .locked)
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacTypingRestsOnIsNeverDialledAgainByItself() async throws {
    let push = PushBench()
    let phone = try TypingPhone(push: push)
    _ = try push.stored(phone.studio, told: .token(1), .development, in: phone.list)
    await phone.arriveReady()
    await phone.after { phone.typing.end() }
    #expect(phone.state.projects.typing.resting[phone.studio.id] != nil)
    let connections = phone.typing.endpoints.count
    await phone.push(.tokenArrived(.token(2)))
    await phone.type(.used)
    await phone.waitForConnections(.seconds(2))
    #expect(phone.typing.endpoints.count == connections, "dialled a Mac typing rests on")
    #expect(phone.requests == [])
  }

  static func owingOff(listRewrittenByAnOlderApp: Bool) async throws -> TypingPhone {
    let push = PushBench()
    let phone = try TypingPhone(push: push)
    var record = try push.stored(phone.studio, told: .token(1), .development, in: phone.list)
    record.isTurningOff = true
    try phone.pushRecords.save(record)
    if listRewrittenByAnOlderApp { try phone.list.setPush(nil, for: phone.studio.id) }
    await phone.arrive()
    #expect(!phone.pushSettings(phone.studio).isOn)
    await phone.push(.tokenArrived(.token(1)))
    await phone.type(.used)
    await phone.letTypingConnect()
    return phone
  }

  @Test(.timeLimit(.minutes(2)))
  func aTurningOffThatCouldntReachTheMacIsToldOnTheNextUse() async throws {
    let phone = try await Self.owingOff(listRewrittenByAnOlderApp: false)
    #expect(phone.requests == [.push(.turnOff)])
  }

  @Test(.timeLimit(.minutes(2)))
  func aKeyWhoseMacRecordAnOlderAppRewroteWithoutItsNotificationsOwesTheMacAnOff() async throws {
    let phone = try await Self.owingOff(listRewrittenByAnOlderApp: true)
    #expect(phone.requests == [.push(.turnOff)], "registered again what the person had turned off")
    if phone.typing.runsInFlight > 0 { await phone.after { phone.typing.answerRun(.success(.carriedOut)) } }
    #expect(!phone.pushSettings(phone.studio).isOn)
    #expect(try phone.pushRecords.record(for: phone.studio.id) == nil, "the key stayed after the Mac took the off")
    #expect(phone.biometrics.asked == 1)
  }

  static func expectsOneOffThenNothingMore(_ phone: TypingPhone) async throws {
    #expect(!phone.pushSettings(phone.studio).isOn)
    await phone.push(.tokenArrived(.token(1)))
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(phone.requests == [.push(.turnOff)])
    if phone.typing.runsInFlight > 0 { await phone.after { phone.typing.answerRun(.success(.carriedOut)) } }
    #expect(!phone.pushSettings(phone.studio).isOn)
    #expect(try phone.pushRecords.record(for: phone.studio.id) == nil, "the key stayed after the Mac took the off")
    await phone.type(.used)
    await phone.push(.tokenArrived(.token(2)))
    await phone.type(.used)
    await phone.waitForConnections(.seconds(2))
    #expect(phone.requests == [.push(.turnOff)], "told the Mac something after the off")
    #expect(!phone.pushSettings(phone.studio).isOn)
  }

  @Test(.timeLimit(.minutes(2)))
  func aTurnOnTheAppEndedBeforeTheMacAnsweredRegistersAgainAfterTheRelaunch() async throws {
    let before = try TypingPhone()
    await before.arrive()
    await before.push(.switchChanged(before.studio.id, true))
    await before.push(.tokenArrived(.token(1)))
    await before.letTypingConnect()
    #expect(before.requests.count == 1, "the turn-on never reached the Mac")
    let key = try before.push.keys.all().first

    let phone = try TypingPhone(relaunching: before)
    await phone.arrive()
    #expect(!phone.pushSettings(phone.studio).isOn)
    await phone.push(.tokenArrived(.token(1)))
    await phone.type(.used)
    await phone.letTypingConnect()
    #expect(phone.requests == [phone.register(.token(1), key: key)].compactMap(\.self), "the turn-on was taken back")
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    #expect(phone.pushSettings(phone.studio).isOn)
    #expect(
      try phone.pushRecords.record(for: phone.studio.id)?.told == PushTold(token: .token(1), environment: .development))
  }

  @Test(.timeLimit(.minutes(2)))
  func notificationsThatWereOnAreTurnedOffOnceAnOlderAppRewroteTheList() async throws {
    let push = PushBench()
    let phone = try TypingPhone(push: push)
    try push.stored(phone.studio, told: .token(1), .development, in: phone.list)
    try phone.list.setPush(nil, for: phone.studio.id)
    await phone.arrive()
    try await Self.expectsOneOffThenNothingMore(phone)
  }

  @Test
  func theEnvironmentIsTheOneTheProvisioningProfileNamesElseProductionAndInTheSimulatorDevelopment() {
    func profile(_ environment: String) -> Data {
      let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>Entitlements</key><dict>\
        <key>aps-environment</key><string>\(environment)</string></dict></dict></plist>
        """
      return Data([0x30, 0x80, 0x06, 0x09]) + Data(plist.utf8) + Data([0xA0, 0x82, 0x00])
    }
    #expect(PushEnvironmentReading.environment(profile: profile("development"), isSimulator: false) == .development)
    #expect(PushEnvironmentReading.environment(profile: profile("production"), isSimulator: false) == .production)
    #expect(PushEnvironmentReading.environment(profile: nil, isSimulator: false) == .production)
    #expect(PushEnvironmentReading.environment(profile: nil, isSimulator: true) == .development)
    #expect(PushEnvironmentReading.environment(profile: Data("garbage".utf8), isSimulator: false) == .production)
  }
}
