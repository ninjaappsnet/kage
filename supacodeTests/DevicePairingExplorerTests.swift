import ConcurrencyExtras
import CryptoKit
import Darwin
import Foundation
import Testing

@testable import supacode

@Suite(.serialized)
nonisolated struct DevicePairingExplorerTests {
  private static let host = DevicePairingHost(
    macName: "Mac", user: "me", port: 22, addresses: ["100.64.0.1"], hostKeys: [PairingExplorer.hostKey])

  private func temporaryHome() throws -> URL {
    let home = URL(filePath: "/tmp/kg-pair-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    return home
  }

  private func makePairing(_ paths: DevicePaths, now: Date = Date()) -> DevicePairing {
    var pairing = DevicePairing(registry: DeviceRegistry(paths: paths))
    pairing.now = { now }
    pairing.isRemoteLoginOn = { _ in true }
    return pairing
  }

  private func request(_ name: String) throws -> DevicePairingRequest {
    DevicePairingRequest(name: name, view: try DeviceGateHost.makeKey(), typing: try DeviceGateHost.makeKey())
  }

  private func code(_ id: UUID, _ request: DevicePairingRequest) -> String {
    DevicePairingCode.code(pairingID: id, view: request.view, typing: request.typing)
  }

  private func pairingLine(_ paths: DevicePaths, _ id: UUID) throws -> String? {
    let text = (try? String(contentsOf: paths.authorizedKeys, encoding: .utf8)) ?? ""
    return text.split(separator: "\n").first { $0.hasSuffix(" kage-pairing-" + id.uuidString.lowercased()) }
      .map(String.init)
  }

  @Test(.timeLimit(.minutes(10)))
  func everyInterleavingOfThePairingStepsKeepsTheRules() async throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    for window in PairingExplorer.windows {
      #expect(PairingExplorer.code(window, .phone) == PairingExplorer.code(window, .collider))
      #expect(PairingExplorer.code(window, .phone) != PairingExplorer.code(window, .stranger))
    }
    let explorer = try await PairingExplorer.explored(home: home)
    #expect(explorer.failures.isEmpty, "\(explorer.failures.prefix(8).joined(separator: "\n"))")
    #expect(explorer.visited > 2_000, "only \(explorer.visited) states")
    let wanted: Set<String> = [
      "start ok", "connected", "sshd refused", "submit ok", "submit tooManyRequests", "submit windowClosed",
      "submit noWindow", "confirm added", "confirm ok", "confirm sharedCode", "confirm windowClosed",
      "mistype wrongCode", "cancel closed", "sweep closed", "sweep ok",
    ]
    #expect(wanted.isSubset(of: explorer.outcomes), "missing \(wanted.subtracting(explorer.outcomes).sorted())")
  }

  @Test
  func aWindowAllowsFiveRequestsByDefaultAndTheSixthChangesNothing() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let pairing = makePairing(paths)
    #expect(pairing.requestCap == 5)
    let invite = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    for index in 0..<5 {
      try pairing.receive(try request("Phone \(index)"), window: invite.id)
    }
    let before = try Data(contentsOf: paths.pairing)
    #expect(throws: DevicePairingProblem.tooManyRequests) {
      try pairing.receive(try request("Phone 6"), window: invite.id)
    }
    #expect(try Data(contentsOf: paths.pairing) == before)
    #expect(try pairing.windows().first?.requests.count == 5)
  }

  @Test
  func theSameRequestTwiceIsRecordedOnce() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let pairing = makePairing(paths)
    let invite = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    let phone = try request("Phone")
    try pairing.receive(phone, window: invite.id)
    try pairing.receive(phone, window: invite.id)
    #expect(try pairing.windows().first?.requests.map(\.name) == ["Phone"])
    let device = try pairing.confirm(invite.id, code: code(invite.id, phone), cliPath: "/opt/kage")
    #expect(device.viewKey == phone.view && device.typingKey == phone.typing && device.name == "Phone")
    #expect(try DeviceRegistry(paths: paths).devices() == [device])
  }

  @Test
  func startWritesOneRestrictedLineThatExpiresWithTheWindow() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let now = Date(timeIntervalSince1970: 1_800_000_000.75)
    let invite = try makePairing(paths, now: now).start(host: Self.host, cliPath: "/opt/kage")
    #expect(invite.expiresAt == Date(timeIntervalSince1970: 1_800_000_300))
    #expect(DevicePairingInvite(text: invite.text) == invite)
    #expect(invite.macName == "Mac" && invite.user == "me" && invite.port == 22)
    #expect(invite.addresses == ["100.64.0.1"] && invite.hostKeys == [PairingExplorer.hostKey])
    let key = DeviceKey(publicKey: try P256.Signing.PrivateKey(rawRepresentation: invite.key).publicKey)
    let id = invite.id.uuidString.lowercased()
    let expected =
      "restrict,expiry-time=\"20270115080500Z\",command=\"'/opt/kage' host gate --pairing \(id)\" "
      + "\(key.text) kage-pairing-\(id)\n"
    #expect(try String(contentsOf: paths.authorizedKeys, encoding: .utf8) == expected)
    let stored = try #require(try makePairing(paths, now: now).windows().first)
    #expect(stored.id == invite.id && stored.pairingKey == key && stored.requests.isEmpty)
    let saved = try String(contentsOf: paths.pairing, encoding: .utf8)
    #expect(!saved.contains(invite.key.base64EncodedString()))
    for url in [paths.pairing, paths.authorizedKeys] {
      let mode = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.posixPermissions]
      #expect(mode as? Int == 0o600)
    }
  }

  @Test
  func startRefusesWithoutRemoteLoginOrHostKeysAndWritesNothing() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    var off = makePairing(paths)
    off.isRemoteLoginOn = { _ in false }
    #expect(throws: DevicePairingProblem.remoteLoginOff) { try off.start(host: Self.host, cliPath: "/opt/kage") }
    var keyless = Self.host
    keyless.hostKeys = []
    #expect(throws: DevicePairingProblem.noHostKeys) {
      try makePairing(paths).start(host: keyless, cliPath: "/opt/kage")
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: home.path(percentEncoded: false)).isEmpty)
  }

  @Test
  func startOpensNoWindowWhoseInviteThePhoneCouldNotRead() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    var unreachable = Self.host
    unreachable.addresses = []
    #expect(throws: DevicePairingProblem.noAddresses) {
      try makePairing(paths).start(host: unreachable, cliPath: "/opt/kage")
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: home.path(percentEncoded: false)).isEmpty)
    let invite = try makePairing(paths).start(host: Self.host, cliPath: "/opt/kage")
    #expect(DevicePairingInvite(text: invite.text) == invite)
  }

  @Test
  func aDeviceAddedAndRemovedWhileAWindowIsOpenLeavesItsLineAndEveryOtherByte() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    try FileManager.default.createDirectory(at: paths.sshFolder, withIntermediateDirectories: true)
    let foreign = Data("# mine\r\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHkx other@mac".utf8)
    try foreign.write(to: paths.authorizedKeys)
    let pairing = makePairing(paths)
    let invite = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    let line = try #require(try pairingLine(paths, invite.id))
    let registry = DeviceRegistry(paths: paths)
    let device = try registry.add(
      name: "Old Phone", viewKey: try DeviceGateHost.makeKey(), typingKey: try DeviceGateHost.makeKey(),
      cliPath: "/opt/kage")
    #expect(try pairingLine(paths, invite.id) == line)
    try registry.remove(device.id)
    #expect(try Data(contentsOf: paths.authorizedKeys) == Data((line + "\n").utf8) + foreign)
    try pairing.cancel(invite.id)
    #expect(try Data(contentsOf: paths.authorizedKeys) == foreign)
  }

  @Test
  func aWindowOpenedAndClosedBesideADeviceLeavesTheDeviceAndEveryOtherByte() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    try FileManager.default.createDirectory(at: paths.sshFolder, withIntermediateDirectories: true)
    let foreign = Data("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHkx other@mac\n\n".utf8)
    try foreign.write(to: paths.authorizedKeys)
    let registry = DeviceRegistry(paths: paths)
    _ = try registry.add(
      name: "Old Phone", viewKey: try DeviceGateHost.makeKey(), typingKey: try DeviceGateHost.makeKey(),
      cliPath: "/opt/kage")
    let withDevice = try Data(contentsOf: paths.authorizedKeys)
    let pairing = makePairing(paths)
    let cancelled = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    try pairing.cancel(cancelled.id)
    #expect(try Data(contentsOf: paths.authorizedKeys) == withDevice)
    let swept = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    try makePairing(paths, now: Date() + 301).sweep()
    #expect(try pairingLine(paths, swept.id) == nil)
    #expect(try Data(contentsOf: paths.authorizedKeys) == withDevice)
    let confirmed = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    let phone = try request("New Phone")
    try pairing.receive(phone, window: confirmed.id)
    let added = try pairing.confirm(confirmed.id, code: code(confirmed.id, phone), cliPath: "/opt/kage")
    let text = try String(contentsOf: paths.authorizedKeys, encoding: .utf8)
    #expect(text.hasSuffix(String(bytes: withDevice, encoding: .utf8) ?? "-"))
    #expect(!text.contains("kage-pairing-"))
    #expect(text.contains("kage-device:\(added.id.uuidString.lowercased()):view"))
    #expect(try registry.devices().count == 2)
  }

  @Test
  func authorizedKeysKageCreatedGoesAwayOnlyWhenNeitherADeviceNorAWindowNeedsIt() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let registry = DeviceRegistry(paths: paths)
    let pairing = makePairing(paths)
    let exists = { FileManager.default.fileExists(atPath: paths.authorizedKeys.path(percentEncoded: false)) }

    let first = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    let device = try registry.add(
      name: "Phone", viewKey: try DeviceGateHost.makeKey(), typingKey: try DeviceGateHost.makeKey(),
      cliPath: "/opt/kage")
    try pairing.cancel(first.id)
    #expect(exists())
    try registry.remove(device.id)
    #expect(!exists())

    let other = try registry.add(
      name: "Phone", viewKey: try DeviceGateHost.makeKey(), typingKey: try DeviceGateHost.makeKey(),
      cliPath: "/opt/kage")
    let second = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    try registry.remove(other.id)
    #expect(exists())
    try pairing.cancel(second.id)
    #expect(!exists())
  }

  @Test(.timeLimit(.minutes(2)))
  func devicesAndWindowsChangingAtOnceNeverLoseALine() async throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    try FileManager.default.createDirectory(at: paths.sshFolder, withIntermediateDirectories: true)
    let foreign = Data("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHkx other@mac\n".utf8)
    try foreign.write(to: paths.authorizedKeys)
    let kept = try await withThrowingTaskGroup(of: [String].self) { group in
      for worker in 0..<8 {
        group.addTask {
          let registry = DeviceRegistry(paths: paths)
          let pairing = makePairing(paths)
          var markers: [String] = []
          for round in 0..<6 {
            if worker.isMultiple(of: 2) {
              let device = try registry.add(
                name: "Phone \(worker)-\(round)", viewKey: try DeviceGateHost.makeKey(),
                typingKey: try DeviceGateHost.makeKey(), cliPath: "/opt/kage")
              if round.isMultiple(of: 2) {
                try registry.remove(device.id)
              } else {
                markers.append("kage-device:\(device.id.uuidString.lowercased()):view")
              }
            } else {
              let invite = try pairing.start(host: Self.host, cliPath: "/opt/kage")
              if round.isMultiple(of: 2) {
                try pairing.cancel(invite.id)
              } else {
                markers.append("kage-pairing-\(invite.id.uuidString.lowercased())")
              }
            }
          }
          return markers
        }
      }
      var all: [String] = []
      for try await markers in group { all += markers }
      return all
    }
    let text = try String(contentsOf: paths.authorizedKeys, encoding: .utf8)
    let lines = text.split(separator: "\n").map(String.init)
    for marker in kept {
      #expect(lines.filter { $0.hasSuffix(" " + marker) }.count == 1, "\(marker)")
    }
    #expect(lines.count == kept.count + kept.filter { $0.hasPrefix("kage-device:") }.count + 1)
    #expect(try Data(contentsOf: paths.authorizedKeys).suffix(foreign.count) == foreign)
    #expect(try makePairing(paths).windows().count == kept.filter { $0.hasPrefix("kage-pairing-") }.count)
  }

  @Test
  func aRefusedStartStillRemovesAnExpiredWindowsKey() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    var unreachable = Self.host
    unreachable.addresses = []
    var keyless = Self.host
    keyless.hostKeys = []
    let refusals: [(DevicePairingHost, DevicePairingProblem)] = [
      (Self.host, .remoteLoginOff), (keyless, .noHostKeys), (unreachable, .noAddresses),
    ]
    for (host, problem) in refusals {
      let expired = try makePairing(paths).start(host: Self.host, cliPath: "/opt/kage")
      var later = makePairing(paths, now: Date() + 301)
      later.isRemoteLoginOn = { _ in problem != .remoteLoginOff }
      #expect(throws: problem) { try later.start(host: host, cliPath: "/opt/kage") }
      #expect(try pairingLine(paths, expired.id) == nil, "\(problem)")
      #expect(!FileManager.default.fileExists(atPath: paths.pairing.path(percentEncoded: false)), "\(problem)")
    }
    let expired = try makePairing(paths).start(host: Self.host, cliPath: "/opt/kage")
    #expect(throws: DeviceRegistryProblem.unsafeCLIPath) {
      try makePairing(paths, now: Date() + 301).start(host: Self.host, cliPath: "/opt/ka'ge")
    }
    #expect(try pairingLine(paths, expired.id) == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func requestsAndConfirmationsAtTheSameMomentPairOneDeviceAtMost() async throws {
    for round in 0..<60 {
      let home = try temporaryHome()
      defer { try? FileManager.default.removeItem(at: home) }
      let paths = DevicePaths(home: home)
      let pairing = makePairing(paths)
      let invite = try pairing.start(host: Self.host, cliPath: "/opt/kage")
      let early = try (0..<2).map { try request("Early \($0)") }
      let late = try (0..<2).map { try request("Late \($0)") }
      for phone in early { try pairing.receive(phone, window: invite.id) }
      let codes = (early + late).map { code(invite.id, $0) }
      let requests: [@Sendable () -> Void] = late.map { phone in
        { try? pairing.receive(phone, window: invite.id) }
      }
      let confirmations: [@Sendable () -> Void] = codes.map { typed in
        { _ = try? pairing.confirm(invite.id, code: typed, cliPath: "/opt/kage") }
      }
      await Self.allAtOnce(requests + confirmations)
      for typed in codes { _ = try? pairing.confirm(invite.id, code: typed, cliPath: "/opt/kage") }
      #expect(try DeviceRegistry(paths: paths).devices().count == 1, "round \(round)")
      #expect(try pairing.windows().isEmpty, "round \(round)")
      #expect(try pairingLine(paths, invite.id) == nil, "round \(round)")
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func aWindowOpenedDuringASweepKeepsItsRecordAndItsKey() async throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    _ = try makePairing(paths, now: Date() - 301).start(host: Self.host, cliPath: "/opt/kage")
    let opener = makePairing(paths)
    let opened = LockIsolated<UUID?>(nil)
    let finished = DispatchSemaphore(value: 0)
    let looks = LockIsolated(0)
    var sweeper = makePairing(paths)
    sweeper.now = {
      let look = looks.withValue { count in
        count += 1
        return count
      }
      if look == 2 {
        DispatchQueue.global().async {
          let invite = try? opener.start(host: Self.host, cliPath: "/opt/kage")
          opened.setValue(invite?.id)
          finished.signal()
        }
        if finished.wait(timeout: .now() + 1) == .success { finished.signal() }
      }
      return Date()
    }
    let sweep = sweeper
    await withCheckedContinuation { continuation in
      DispatchQueue.global().async {
        try? sweep.sweep()
        finished.wait()
        continuation.resume()
      }
    }
    let id = try #require(opened.value)
    #expect(looks.value == 2)
    #expect(try opener.windows().map(\.id) == [id])
    #expect(try pairingLine(paths, id) != nil)
  }

  private static func allAtOnce(_ steps: [@Sendable () -> Void]) async {
    await withCheckedContinuation { continuation in
      DispatchQueue.global().async {
        DispatchQueue.concurrentPerform(iterations: steps.count) { steps[$0]() }
        continuation.resume()
      }
    }
  }

  @Test
  func sweepWithNothingToSweepTouchesNothing() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    try makePairing(paths).sweep()
    #expect(try FileManager.default.contentsOfDirectory(atPath: home.path(percentEncoded: false)).isEmpty)

    let pairing = makePairing(paths)
    _ = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    let old = Date(timeIntervalSince1970: 1_700_000_000)
    let watched = [paths.folder, paths.sshFolder, paths.authorizedKeys, paths.pairing]
    for url in watched {
      try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: url.path(percentEncoded: false))
    }
    let before = try watched.map { try FileManager.default.attributesOfItem(atPath: $0.path(percentEncoded: false)) }
    let listing = try FileManager.default.contentsOfDirectory(atPath: paths.folder.path(percentEncoded: false))
    try pairing.sweep()
    let after = try watched.map { try FileManager.default.attributesOfItem(atPath: $0.path(percentEncoded: false)) }
    for (old, new) in zip(before, after) {
      #expect(old[.modificationDate] as? Date == new[.modificationDate] as? Date)
      #expect(old[.posixPermissions] as? Int == new[.posixPermissions] as? Int)
      #expect(old[.systemFileNumber] as? Int == new[.systemFileNumber] as? Int)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: paths.folder.path(percentEncoded: false)) == listing)
  }

  @Test
  func confirmAddsOnlyTheOneRequestWithTheTypedCode() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let pairing = makePairing(paths)
    let invite = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    let phone = try request("Phone")
    let other = try request("Other")
    try pairing.receive(other, window: invite.id)
    try pairing.receive(phone, window: invite.id)
    let wrong = (0..<10).map { String(repeating: String($0), count: 6) }
      .first { ![code(invite.id, phone), code(invite.id, other)].contains($0) }!
    #expect(throws: DevicePairingProblem.wrongCode) {
      try pairing.confirm(invite.id, code: wrong, cliPath: "/opt/kage")
    }
    #expect(try DeviceRegistry(paths: paths).devices().isEmpty)
    let device = try pairing.confirm(invite.id, code: code(invite.id, phone), cliPath: "/opt/kage")
    #expect(device.name == "Phone" && device.viewKey == phone.view)
    #expect(throws: DevicePairingProblem.noWindow) {
      try pairing.confirm(invite.id, code: code(invite.id, other), cliPath: "/opt/kage")
    }
    #expect(throws: DevicePairingProblem.noWindow) { try pairing.receive(other, window: invite.id) }
    #expect(try DeviceRegistry(paths: paths).devices() == [device])
    #expect(!FileManager.default.fileExists(atPath: paths.pairing.path(percentEncoded: false)))
  }

  @Test
  func aPhoneThisMacAlreadyHasKeepsItsEntryAndGetsFreshLines() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let registry = DeviceRegistry(paths: paths)
    let pairing = makePairing(paths)
    let tablet = try registry.add(
      name: "Tablet", viewKey: try DeviceGateHost.makeKey(), typingKey: try DeviceGateHost.makeKey(),
      cliPath: "/opt/kage")
    let phone = try request("Phone")
    let first = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    try pairing.receive(phone, window: first.id)
    let added = try pairing.confirm(first.id, code: code(first.id, phone), cliPath: "/opt/kage")
    let second = try pairing.start(host: Self.host, cliPath: "/opt/new/kage")
    try pairing.receive(phone, window: second.id)
    let again = try pairing.confirm(second.id, code: code(second.id, phone), cliPath: "/opt/new/kage")
    #expect(again == added)
    #expect(try registry.devices() == [tablet, added])
    let lines = try String(contentsOf: paths.authorizedKeys, encoding: .utf8).split(separator: "\n")
    #expect(lines.count == 4)
    #expect(lines.count { $0.contains("'/opt/new/kage'") && $0.contains(added.id.uuidString.lowercased()) } == 2)
    #expect(lines.count { $0.contains("'/opt/kage'") && $0.contains(tablet.id.uuidString.lowercased()) } == 2)
    #expect(!lines.contains { $0.contains("kage-pairing-") })
  }

  @Test
  func aPhoneWhoseLinesWereRemovedByHandIsStillListedOnceAfterPairingAgain() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let registry = DeviceRegistry(paths: paths)
    let pairing = makePairing(paths)
    let phone = try request("Phone")
    let added = try registry.add(
      name: "Phone", viewKey: phone.view, typingKey: phone.typing, cliPath: "/opt/kage")
    try Data("ssh-ed25519 AAAA someone\n".utf8).write(to: paths.authorizedKeys)
    let window = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    try pairing.receive(phone, window: window.id)
    _ = try pairing.confirm(window.id, code: code(window.id, phone), cliPath: "/opt/kage")
    #expect(try registry.devices() == [added])
    let text = try String(contentsOf: paths.authorizedKeys, encoding: .utf8)
    #expect(text.contains(phone.view.text) && text.contains(phone.typing.text))
    #expect(text.hasSuffix("ssh-ed25519 AAAA someone\n"))
  }

  @Test
  func aRequestThatSharesOnlySomeKeysWithADeviceIsRefused() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let registry = DeviceRegistry(paths: paths)
    let pairing = makePairing(paths)
    let keys = try (0..<5).map { _ in try DeviceGateHost.makeKey() }
    _ = try registry.add(name: "A", viewKey: keys[0], typingKey: keys[1], cliPath: "/opt/kage")
    _ = try registry.add(name: "B", viewKey: keys[2], typingKey: keys[3], cliPath: "/opt/kage")
    let devices = try registry.devices()
    let overlaps = [(keys[0], keys[4]), (keys[4], keys[1]), (keys[1], keys[0]), (keys[0], keys[3])]
    for (view, typing) in overlaps {
      let window = try pairing.start(host: Self.host, cliPath: "/opt/kage")
      let before = try Data(contentsOf: paths.authorizedKeys)
      let request = DevicePairingRequest(name: "C", view: view, typing: typing)
      try pairing.receive(request, window: window.id)
      #expect(throws: DeviceRegistryProblem.keyInUse) {
        try pairing.confirm(window.id, code: code(window.id, request), cliPath: "/opt/kage")
      }
      #expect(try registry.devices() == devices)
      #expect(try Data(contentsOf: paths.authorizedKeys) == before)
      try pairing.cancel(window.id)
    }
    try Data().write(to: paths.authorizedKeys)
    #expect(throws: DeviceRegistryProblem.keyInUse) {
      try registry.add(name: "C", viewKey: keys[0], typingKey: keys[4], cliPath: "/opt/kage")
    }
    #expect(try registry.devices() == devices)
  }

  @Test(.timeLimit(.minutes(1)))
  func everyPairingStepWaitsForTheRegistryLock() async throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let pairing = makePairing(paths)
    let phone = try request("Phone")
    let invite = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    try pairing.receive(phone, window: invite.id)
    let typed = code(invite.id, phone)
    let afterExpiry = makePairing(paths, now: Date() + 301)
    let steps: [(String, @Sendable () throws -> Void)] = [
      ("start", { _ = try pairing.start(host: Self.host, cliPath: "/opt/kage") }),
      ("receive", { try pairing.receive(phone, window: invite.id) }),
      ("confirm", { _ = try pairing.confirm(invite.id, code: typed, cliPath: "/opt/kage") }),
      ("cancel", { try pairing.cancel(invite.id) }),
      ("sweep", { try afterExpiry.sweep() }),
    ]
    for (name, step) in steps {
      let finished = DispatchSemaphore(value: 0)
      let waited = await withCheckedContinuation { continuation in
        DispatchQueue.global().async {
          let descriptor = open(paths.lock.path(percentEncoded: false), O_RDWR | O_CLOEXEC)
          flock(descriptor, LOCK_EX)
          DispatchQueue.global().async {
            try? step()
            finished.signal()
          }
          let early = finished.wait(timeout: .now() + 1) == .success
          close(descriptor)
          if !early { finished.wait() }
          continuation.resume(returning: !early)
        }
      }
      #expect(waited, "\(name) ran while another process held the registry lock")
    }
  }

  @Test
  func confirmWritesTheDeviceLinesBeforeOrWithRemovingThePairingLine() throws {
    let home = try temporaryHome()
    defer { try? FileManager.default.removeItem(at: home) }
    let paths = DevicePaths(home: home)
    let writes = LockIsolated<[Data]>([])
    var registry = DeviceRegistry(paths: paths)
    registry.wroteAuthorizedKeys = { written in writes.withValue { $0.append(written) } }
    var pairing = DevicePairing(registry: registry)
    pairing.isRemoteLoginOn = { _ in true }
    let invite = try pairing.start(host: Self.host, cliPath: "/opt/kage")
    let phone = try request("Phone")
    try pairing.receive(phone, window: invite.id)
    writes.setValue([])
    let device = try pairing.confirm(invite.id, code: code(invite.id, phone), cliPath: "/opt/kage")
    let pairingMarker = " kage-pairing-" + invite.id.uuidString.lowercased()
    let deviceMarkers = DeviceAccess.allCases.map { " kage-device:\(device.id.uuidString.lowercased()):\($0.rawValue)" }
    #expect(!writes.value.isEmpty)
    for written in writes.value {
      let text = String(bytes: written, encoding: .utf8) ?? ""
      guard !text.contains(pairingMarker) else { continue }
      #expect(deviceMarkers.allSatisfy(text.contains), "the pairing line went before the device lines: \(text)")
    }
    #expect(writes.value.last == (try Data(contentsOf: paths.authorizedKeys)))
  }
}
