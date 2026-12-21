import ConcurrencyExtras
import Darwin
import Dependencies
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

/// A device removing itself from this Mac through the gate: the phone's Forget This Mac.
@MainActor
@Suite(.serialized)
struct DeviceForgetTests {
  private static let request = "kage1 forget-device"
  private static let refused: Int32 = 77

  private func lines(_ host: DeviceGateHost) -> [String] {
    let data = (try? Data(contentsOf: host.paths.authorizedKeys)) ?? Data()
    return (String(bytes: data, encoding: .utf8) ?? "").split(separator: "\n").map(String.init)
  }

  @Test func theRequestNamesNoDevice() {
    #expect(DeviceGateRequest.parse(Self.request) == .success(.forgetThisDevice))
    #expect(DeviceGateRequest.forgetThisDevice.command == Self.request)
    #expect(DeviceGateRequest.forgetThisDevice.action.neededAccess == .typing)
    #expect(DeviceGateRequest.forgetThisDevice.target == nil)
    for command in ["forget-device \(UUID().uuidString)", "forget-device now"] {
      #expect(DeviceGateRequest.parse("kage1 " + command) == .failure(.malformed), "\(command)")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func theViewKeyCantRemoveTheDevice() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let before = lines(host)
    let run = try await host.gate(Self.request, as: device, .view)
    #expect(run.status == Self.refused, "\(run)")
    #expect(run.error.contains(DeviceGateRefusal.needsTypingKey.message))
    #expect(try DeviceRegistry(paths: host.paths).devices() == [device])
    #expect(lines(host) == before)
  }

  @Test(.timeLimit(.minutes(2)))
  func theTypingKeyRemovesExactlyItsOwnDevice() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    try FileManager.default.createDirectory(at: host.paths.sshFolder, withIntermediateDirectories: true)
    try Data("ssh-ed25519 AAAA me@mac\n".utf8).write(to: host.paths.authorizedKeys)
    let (mine, other) = (try host.addDevice(name: "Mine"), try host.addDevice(name: "Other"))
    let registry = DeviceRegistry(paths: host.paths)
    try registry.changePush(.register(PushPhone().address()), of: mine.id)
    try registry.changePush(.register(PushPhone().address()), of: other.id)
    let others = try #require(try registry.devices().first { $0.id == other.id })
    #expect(others.push != nil)
    let before = lines(host)

    let run = try await host.gate(Self.request, as: mine, .typing)
    #expect(run.status == 0, "\(run)")
    #expect(run.output == DeviceSelfRemoval.answer + "\n")
    #expect(try registry.devices() == [others])
    let after = lines(host)
    #expect(after == before.filter { !$0.contains(mine.viewKey.text) && !$0.contains(mine.typingKey.text) })
    #expect(before.count - after.count == 2)
    #expect(after.contains("ssh-ed25519 AAAA me@mac"))
    #expect(after.contains { $0.contains(other.viewKey.text) } && after.contains { $0.contains(other.typingKey.text) })
  }

  @Test(.timeLimit(.minutes(2)))
  func itWorksWhileKageIsClosed() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    host.answersSnapshot.setValue(false)
    let device = try host.addDevice()
    let run = try await host.gate(
      Self.request, as: device, .typing, extra: ["SUPACODE_SOCKET_PATH": "/tmp/no-such-socket"])
    #expect(run.status == 0, "\(run)")
    #expect(try DeviceRegistry(paths: host.paths).devices().isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func afterTheRemovalNoRequestOfTheDeviceIsServed() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let removal = try await host.gate(Self.request, as: device, .typing)
    #expect(removal.status == 0, "\(removal)")
    for access in DeviceAccess.allCases {
      for command in ["kage1 snapshot", Self.request] {
        let run = try await host.gate(command, as: device, access)
        #expect(run.status == Self.refused, "\(access) \(command): \(run)")
        #expect(run.output.isEmpty)
        #expect(run.error.contains(DeviceGateRefusal.unknownDevice.message))
      }
    }
  }

  @Test func theAnswerIsWrittenAfterTheRecordIsGoneAndBeforeTheOtherConnectionsEnd() throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let steps = LockIsolated<[String]>([])
    let ended = LockIsolated<Set<ProcessIdentity>>([])
    var registry = DeviceRegistry(paths: host.paths)
    registry.observe = { step, _ in steps.withValue { $0.append("\(step)") } }
    registry.end = { identities in
      ended.setValue(identities)
      steps.withValue { $0.append("ended") }
    }
    try registry.record(device.id, process: getpid())
    try registry.record(device.id, process: getppid())
    let other = try #require(ProcessIdentity.of(getppid()))
    let removal = DeviceSelfRemoval(registry: registry, id: device.id, process: getpid())
    try removal.run {
      let isGone = (try? registry.devices().isEmpty) == true
      steps.withValue { $0.append(isGone ? "answer after forget" : "answer before forget") }
    }
    #expect(steps.value == ["forget", "answer after forget", "ended"])
    #expect(ended.value == [other])
    #expect(!FileManager.default.fileExists(atPath: host.paths.connections(device.id).path(percentEncoded: false)))
  }

  @Test func anAnswerThatCantBeWrittenStillEndsTheOtherConnections() throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let ended = LockIsolated<Set<ProcessIdentity>>([])
    var registry = DeviceRegistry(paths: host.paths)
    registry.end = { identities in ended.setValue(identities) }
    try registry.record(device.id, process: getppid())
    let other = try #require(ProcessIdentity.of(getppid()))
    #expect(throws: CocoaError.self) {
      try DeviceSelfRemoval(registry: registry, id: device.id, process: getpid()).run {
        throw CocoaError(.fileWriteUnknown)
      }
    }
    #expect(ended.value == [other])
    #expect(try registry.devices().isEmpty)
  }

  @Test(.dependencies, .timeLimit(.minutes(2)))
  func nothingWaitingForTheRemovedDeviceIsSentAfterwards() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let (mine, theirs) = (PushPhone(), PushPhone())
    let device = try host.addDevice(name: "Mine")
    let other = try host.addDevice(name: "Other")
    let registry = DeviceRegistry(paths: host.paths)
    try registry.changePush(.register(mine.address()), of: device.id)
    try registry.changePush(.register(theirs.address()), of: other.id)
    let bench = try PushBench()
    bench.launch(storage: .live(home: host.paths.home))
    bench.reply.setValue { _, _ in nil }
    func sent(to id: UUID) -> Int { bench.sent.value.filter { $0.delivery.device == id }.count }

    await bench.say(.question)
    #expect(sent(to: device.id) == 1 && sent(to: other.id) == 1)
    let removal = try await host.gate(Self.request, as: device, .typing)
    #expect(removal.status == 0, "\(removal)")
    await bench.pass(300)
    #expect(sent(to: device.id) == 1)
    #expect(sent(to: other.id) > 1, "nothing was sent again at all")
  }
}
