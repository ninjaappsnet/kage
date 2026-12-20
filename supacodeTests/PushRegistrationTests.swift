import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
struct PushRegistrationTests {
  private let phone = PushPhone()

  private func command(_ phone: PushPhone, _ environment: DevicePushEnvironment = .production) throws -> String {
    try "kage1 push-register " + phone.address(environment).arguments.joined(separator: " ")
  }

  private func push(_ device: PairedDevice, in host: DeviceGateHost) throws -> DevicePushRegistration? {
    try #require(try DeviceRegistry(paths: host.paths).devices().first { $0.id == device.id }).push
  }

  // MARK: - What a device asks for.

  @Test func aRequestNamesServiceTokenAndKey() throws {
    let address = try phone.address(.development)
    #expect(DeviceGateRequest.parse(try command(phone, .development)) == .success(.push(.register(address))))
    #expect(DeviceGateRequest.parse("kage1 push-off") == .success(.push(.turnOff)))
    for request in [DeviceGateRequest.push(.register(address)), .push(.turnOff)] {
      #expect(DeviceGateRequest.parse(request.command) == .success(request))
      #expect(request.action.neededAccess == .typing)
      #expect(request.target == nil)
    }
  }

  @Test func anythingElseIsRefused() throws {
    let token = DevicePushAddress.hex(phone.token)
    let key = DevicePushAddress.hex(phone.publicKey)
    let wrong = [
      "push-register", "push-register production \(token)", "push-register production \(token) \(key) x",
      "push-register sandbox \(token) \(key)", "push-register production \(token.uppercased())Z \(key)",
      "push-register production \(token)0 \(key)", "push-register production \(token) \(key.dropLast(2))",
      "push-register production \(token.prefix(30)) \(key)",
      "push-register production \(String(repeating: "ab", count: 129)) \(key)",
      "push-register production \(token) \(String(repeating: "00", count: 32))",
      "push-register production ../\(token) \(key)", "push-off now",
    ]
    for command in wrong { #expect(DeviceGateRequest.parse("kage1 " + command) == .failure(.malformed), "\(command)") }
  }

  // MARK: - Through the gate.

  @Test(.timeLimit(.minutes(2)))
  func aDeviceChangesOnlyItsOwnRegistration() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let (mine, other) = (try host.addDevice(name: "Mine"), try host.addDevice(name: "Other"))
    let others = PushPhone()
    try DeviceRegistry(paths: host.paths).changePush(.register(others.address()), of: other.id)
    let before = try push(other, in: host)
    let run = try await host.gate(command(phone), as: mine, .typing)
    #expect(run.status == 0 && run.output.isEmpty && run.error.isEmpty, "\(run)")
    let registration = try #require(try push(mine, in: host))
    #expect(registration.token == phone.token && registration.publicKey == phone.publicKey)
    #expect(registration.environment == .production)
    #expect(try push(other, in: host) == before && before?.token == others.token)
    let off = try await host.gate("kage1 push-off", as: mine, .typing)
    #expect(off.status == 0, "\(off)")
    #expect(try push(mine, in: host) == nil)
    #expect(try push(other, in: host) == before)
  }

  @Test(.timeLimit(.minutes(2)))
  func onlyTheTypingKeyOfAPairedDeviceMay() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let viewing = try await host.gate(command(phone), as: device, .view)
    #expect(viewing.status != 0)
    let stranger = try await host.gate(command(phone), deviceID: UUID(), .typing)
    #expect(stranger.status != 0)
    #expect(try push(device, in: host) == nil)
    #expect(try DeviceRegistry(paths: host.paths).devices().count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func itWorksWhileKageIsClosed() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    host.answersSnapshot.setValue(false)
    let device = try host.addDevice()
    let run = try await host.gate(
      command(phone), as: device, .typing, extra: ["SUPACODE_SOCKET_PATH": "/tmp/no-such-socket"])
    #expect(run.status == 0, "\(run)")
    #expect(try push(device, in: host)?.token == phone.token)
  }

  // MARK: - The device's record.

  @Test func everyRegisteringHasAnIdOfItsOwnAndAKeyKeepsIts() throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let registry = DeviceRegistry(paths: host.paths)
    func register(_ phone: PushPhone) throws -> DevicePushRegistration {
      try registry.changePush(.register(phone.address()), of: device.id)
      return try #require(try push(device, in: host))
    }
    let first = try register(phone)
    let again = try register(phone)
    #expect(again.registrationID != first.registrationID && again.keyID == first.keyID)
    var renewed = phone
    renewed.token = PushPhone().token
    let newToken = try register(renewed)
    #expect(newToken.keyID == first.keyID && newToken.token == renewed.token)
    let newKey = try register(PushPhone())
    #expect(newKey.keyID != first.keyID)
    #expect(Set([first, again, newToken, newKey].map(\.registrationID)).count == 4)
    #expect(throws: DeviceRegistryProblem.unknownDevice) { try registry.changePush(.turnOff, of: UUID()) }
  }

  @Test func appleEndsOnlyTheRegistrationItWasAskedAbout() throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let registry = DeviceRegistry(paths: host.paths)
    let end = DevicePushEnd(reason: "Unregistered", date: PushBench.start)
    try registry.changePush(.register(phone.address()), of: device.id)
    let old = try #require(try push(device, in: host))
    try registry.changePush(.register(phone.address()), of: device.id)
    #expect(try registry.endPush(of: device.id, registration: old.registrationID, end))
    let new = try #require(try push(device, in: host))
    #expect(try registry.endPush(of: device.id, registration: new.registrationID, end))
    let ended = try #require(try registry.devices().first)
    #expect(ended.push == nil && ended.pushEnd == end)
    #expect(try registry.endPush(of: UUID(), registration: new.registrationID, end))
    try registry.changePush(.register(phone.address()), of: device.id)
    #expect(try registry.devices().first?.pushEnd == nil)
  }

  @Test func sendingNeverWaitsForTheLock() throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let registry = DeviceRegistry(paths: host.paths)
    try registry.changePush(.register(phone.address()), of: device.id)
    let registration = try #require(try push(device, in: host))
    let end = DevicePushEnd(reason: "x", date: PushBench.start)
    let descriptor = open(host.paths.lock.path(percentEncoded: false), O_RDWR)
    try #require(descriptor >= 0 && flock(descriptor, LOCK_EX) == 0)
    #expect(try registry.whileFree { $0.count } == nil)
    #expect(try !registry.endPush(of: device.id, registration: registration.registrationID, end))
    close(descriptor)
    #expect(try registry.whileFree { $0.count } == 1)
    #expect(try push(device, in: host) == registration)
    let isHeld = try registry.whileFree { _ in
      let other = open(host.paths.lock.path(percentEncoded: false), O_RDWR)
      defer { close(other) }
      return flock(other, LOCK_SH | LOCK_NB) != 0
    }
    #expect(isHeld == true)
  }

  @Test func removingADeviceRemovesItsRegistration() throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let registry = DeviceRegistry(paths: host.paths)
    try registry.changePush(.register(phone.address()), of: device.id)
    try registry.remove(device.id)
    for file in try HomeFiles.all(in: host.paths.home) {
      #expect(!file.holds(phone.token) && !file.holds(phone.publicKey), "\(file.url.lastPathComponent)")
    }
  }

  @Test func aRecordOfAnOlderKageStillReads() throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let text = try HomeFiles.all(in: host.paths.home).compactMap { String(bytes: $0.data, encoding: .utf8) }.joined()
    #expect(!text.contains("push"))
    #expect(try DeviceRegistry(paths: host.paths).devices() == [device])
  }
}

/// Every file below a folder, hidden ones too.
nonisolated struct HomeFiles {
  var url: URL
  var data: Data

  static func all(in folder: URL) throws -> [HomeFiles] {
    let walker = try #require(
      FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]))
    return walker.compactMap { $0 as? URL }
      .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
      .compactMap { url in (try? Data(contentsOf: url)).map { HomeFiles(url: url, data: $0) } }
  }

  func holds(_ secret: Data) -> Bool { Self.holds(data, secret) }

  /// As it is, in hex, or in base64 of any alignment, also broken into lines and escaped the way JSON does it.
  static func holds(_ data: Data, _ secret: Data) -> Bool {
    let spellings = (0..<3).map { shift in
      let text = (Data(repeating: 0, count: shift) + secret).base64EncodedString()
      return String(text.dropFirst(4 * ((shift + 2) / 3)).dropLast(4))
    }
    let hex = DevicePushAddress.hex(secret)
    let all = [secret] + ([hex, hex.uppercased()] + spellings).map { Data($0.utf8) }
    let unbroken = withoutBreaks(data)
    return all.contains { data.range(of: $0) != nil || unbroken.range(of: $0) != nil }
  }

  private static func withoutBreaks(_ data: Data) -> Data {
    let backslash = UInt8(ascii: "\\")
    var bytes = Data(capacity: data.count)
    var isEscaped = false
    for byte in data {
      defer { isEscaped = byte == backslash }
      let isBreak = isEscaped ? "nrt".utf8.contains(byte) : " \n\r\t".utf8.contains(byte)
      if byte != backslash, !isBreak { bytes.append(byte) }
    }
    return bytes
  }
}
