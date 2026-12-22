import Foundation
import Testing

@testable import supacode

extension PushRegistrationTests {
  private static func registering(_ phone: PushPhone) throws -> String {
    try "kage1 push-register " + phone.address().arguments.joined(separator: " ")
  }

  @Test(.timeLimit(.minutes(2)))
  func aRecordRegisteringWithATokenAnotherRecordHoldsTakesItOverBeforeItIsAnsweredAndTheOtherTakesItBack()
    async throws
  {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let (old, new) = (try host.addDevice(name: "Phone"), try host.addDevice(name: "Phone"))
    let before = PushPhone()
    var after = PushPhone()
    after.token = before.token
    let registry = DeviceRegistry(paths: host.paths)
    try registry.changePush(.register(before.address()), of: old.id)

    let run = try await host.gate(Self.registering(after), as: new, .typing)
    #expect(run.status == 0, "\(run)")
    let devices = try registry.devices()
    #expect(devices.first { $0.id == old.id }?.push == nil, "the old record still holds the token")
    #expect(devices.first { $0.id == old.id }?.pushEnd == nil, "shown as Apple's refusal")
    #expect(devices.first { $0.id == new.id }?.push?.publicKey == after.publicKey)
    #expect(devices.filter { $0.push?.token == before.token }.count == 1)

    let back = try await host.gate(Self.registering(before), as: old, .typing)
    #expect(back.status == 0, "\(back)")
    let now = try registry.devices()
    #expect(now.first { $0.id == new.id }?.push == nil)
    #expect(now.first { $0.id == old.id }?.push?.publicKey == before.publicKey)
    #expect(now.filter { $0.push?.token == before.token }.count == 1)
  }
}

extension DeviceRegistryTests {
  @Test func takingATokenOverEndsOnlyTheRegistrationsWithThatTokenAndLeavesTheirAccess() throws {
    let paths = DevicePaths(
      home: URL(filePath: "/tmp/kg-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory))
    try FileManager.default.createDirectory(at: paths.sshFolder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: paths.home) }
    let registry = DeviceRegistry(paths: paths)
    func add() throws -> PairedDevice {
      try registry.add(
        name: "Phone", viewKey: DeviceGateHost.makeKey(), typingKey: DeviceGateHost.makeKey(), cliPath: "/opt/kage")
    }
    let (old, new, other) = (try add(), try add(), try add())
    let phone = PushPhone()
    var again = PushPhone()
    again.token = phone.token
    try registry.changePush(.register(phone.address()), of: old.id)
    try registry.changePush(.register(PushPhone().address()), of: other.id)
    let untouched = try registry.devices().first { $0.id == other.id }
    try registry.changePush(.register(again.address()), of: new.id)
    try registry.changePush(.register(again.address()), of: new.id)

    let devices = try registry.devices()
    #expect(devices.first { $0.id == old.id }?.push == nil)
    #expect(devices.first { $0.id == other.id } == untouched)
    #expect(devices.first { $0.id == new.id }?.push?.token == phone.token)
    let keys = try String(contentsOf: paths.authorizedKeys, encoding: .utf8)
    #expect(keys.contains(old.typingKey.text) && keys.contains(old.viewKey.text))
  }
}
