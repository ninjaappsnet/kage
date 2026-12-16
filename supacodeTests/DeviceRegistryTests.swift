import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

nonisolated struct DeviceRegistryTests {
  private let paths: DevicePaths

  init() throws {
    paths = DevicePaths(
      home: URL(filePath: "/tmp/kg-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory))
    try FileManager.default.createDirectory(at: paths.sshFolder, withIntermediateDirectories: true)
  }

  private func cleanUp() { try? FileManager.default.removeItem(at: paths.home) }

  private var registry: DeviceRegistry { DeviceRegistry(paths: paths) }

  private func add(_ name: String = "Phone") throws -> PairedDevice {
    try registry.add(
      name: name, viewKey: DeviceGateHost.makeKey(), typingKey: DeviceGateHost.makeKey(), cliPath: "/opt/kage")
  }

  @Test(arguments: [
    "", "ssh-ed25519 AAAA me@mac\n", "ssh-ed25519 AAAA me@mac", "# note\n\nssh-rsa BBBB a\r\nssh-rsa CCCC b\n\n",
  ])
  func addingKeepsTheFileAndRemovingRestoresIt(_ original: String) throws {
    defer { cleanUp() }
    try Data(original.utf8).write(to: paths.authorizedKeys)
    let device = try add()
    let added = try String(contentsOf: paths.authorizedKeys, encoding: .utf8)
    #expect(added.hasSuffix(original))
    #expect(added.count > original.count)
    #expect(added.contains(device.viewKey.text))
    #expect(added.contains(device.typingKey.text))
    let mode =
      try FileManager.default.attributesOfItem(
        atPath: paths.authorizedKeys.path(percentEncoded: false))[.posixPermissions] as? Int
    #expect(mode == 0o600)
    #expect(try registry.devices() == [device])

    try registry.remove(device.id)
    #expect(try Data(contentsOf: paths.authorizedKeys) == Data(original.utf8))
    #expect(try registry.devices().isEmpty)
  }

  @Test func aFileThatWasNotThereIsGoneAgain() throws {
    defer { cleanUp() }
    let first = try add("Phone")
    let second = try add("Tablet")
    #expect(FileManager.default.fileExists(atPath: paths.authorizedKeys.path(percentEncoded: false)))
    try registry.remove(first.id)
    let left = try String(contentsOf: paths.authorizedKeys, encoding: .utf8)
    #expect(left.contains(second.viewKey.text))
    #expect(!left.contains(first.viewKey.text))
    try registry.remove(second.id)
    #expect(!FileManager.default.fileExists(atPath: paths.authorizedKeys.path(percentEncoded: false)))
  }

  @Test func linesAddedAfterwardsSurvive() throws {
    defer { cleanUp() }
    try Data("ssh-rsa OLD a\n".utf8).write(to: paths.authorizedKeys)
    let device = try add()
    let now = try String(contentsOf: paths.authorizedKeys, encoding: .utf8)
    try Data((now + "ssh-rsa NEW b\n").utf8).write(to: paths.authorizedKeys)
    try registry.remove(device.id)
    #expect(try String(contentsOf: paths.authorizedKeys, encoding: .utf8) == "ssh-rsa OLD a\nssh-rsa NEW b\n")
  }

  @Test func everyKeyIsConfinedToTheGate() throws {
    defer { cleanUp() }
    let device = try add()
    let id = device.id.uuidString.lowercased()
    let lines = try String(contentsOf: paths.authorizedKeys, encoding: .utf8).split(separator: "\n").map(String.init)
    #expect(lines.count == 2)
    let gate = "command=\"'/opt/kage' host gate --device \(id) --access"
    #expect(lines.first?.hasPrefix("restrict,\(gate) view\" \(device.viewKey.text) ") == true)
    #expect(lines.last?.hasPrefix("restrict,pty,\(gate) typing\" \(device.typingKey.text) ") == true)
  }

  @Test func aLinkedFileStaysALink() throws {
    defer { cleanUp() }
    let real = paths.home.appending(path: "keys")
    try Data("ssh-rsa OLD a\n".utf8).write(to: real)
    try FileManager.default.createSymbolicLink(at: paths.authorizedKeys, withDestinationURL: real)
    let device = try add()
    #expect(try String(contentsOf: real, encoding: .utf8).contains(device.viewKey.text))
    try registry.remove(device.id)
    #expect(try String(contentsOf: real, encoding: .utf8) == "ssh-rsa OLD a\n")
    let link = try FileManager.default.destinationOfSymbolicLink(
      atPath: paths.authorizedKeys.path(percentEncoded: false))
    #expect(link == real.path(percentEncoded: false))
  }

  @Test func unsafeDevicesAreRefused() throws {
    defer { cleanUp() }
    let key = try DeviceGateHost.makeKey()
    let other = try DeviceGateHost.makeKey()
    try Data("\(key.text) me\n".utf8).write(to: paths.authorizedKeys)
    let before = try Data(contentsOf: paths.authorizedKeys)
    #expect(throws: DeviceRegistryProblem.keyInUse) {
      try registry.add(name: "a", viewKey: other, typingKey: key, cliPath: "/opt/kage")
    }
    #expect(throws: DeviceRegistryProblem.sameKeys) {
      try registry.add(name: "a", viewKey: other, typingKey: other, cliPath: "/opt/kage")
    }
    let fresh = try DeviceGateHost.makeKey()
    for name in ["", "a\nssh-rsa AAAA", String(repeating: "a", count: 65)] {
      #expect(throws: DeviceRegistryProblem.invalidName) {
        try registry.add(name: name, viewKey: other, typingKey: fresh, cliPath: "/opt/kage")
      }
    }
    #expect(throws: DeviceRegistryProblem.unsafeCLIPath) {
      try registry.add(name: "a", viewKey: other, typingKey: fresh, cliPath: "/opt/ka\"ge")
    }
    #expect(try Data(contentsOf: paths.authorizedKeys) == before)
    #expect(try registry.devices().isEmpty)
  }

  @Test func onlyAPlainP256KeyIsAKey() throws {
    defer { cleanUp() }
    let key = try DeviceGateHost.makeKey()
    #expect(DeviceKey(key.text + " comment") == key)
    for text in [
      "", "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA==", "command=\"id\" " + key.text, key.text + "\nssh-rsa AAAA x",
      DeviceKey.type + " AAAA", DeviceKey.type,
    ] {
      #expect(DeviceKey(text) == nil, "\(text)")
    }
  }

  @Test func anUnknownDeviceCannotConnect() throws {
    defer { cleanUp() }
    let device = try add()
    #expect(try registry.connect(device.id) == device)
    registry.disconnect(device.id)
    #expect(throws: DeviceRegistryProblem.unknownDevice) { try registry.connect(UUID()) }
    try registry.remove(device.id)
    #expect(throws: DeviceRegistryProblem.unknownDevice) { try registry.connect(device.id) }
  }

  @Test func removalEndsAConnectionInEveryOrder() throws {
    defer { cleanUp() }
    for order in Self.interleavings(DeviceRegistry.connectSteps, DeviceRegistry.removeSteps) {
      let device = try add()
      let ended = LockIsolated<Set<ProcessIdentity>>([])
      var registry = registry
      registry.end = { identities in ended.withValue { $0.formUnion(identities) } }
      var isRefused = false
      for step in order {
        do {
          try registry.perform(step, device.id, process: getpid())
        } catch {
          isRefused = isRefused || step == .confirm
        }
      }
      let isEnded = ended.value.contains { $0.pid == getpid() }
      #expect(isRefused || isEnded, "\(order)")
    }
  }

  private enum Event: Equatable {
    case gate(Int, DeviceConnectionStep)
    case disconnect(Int)
    case removal(DeviceConnectionStep)
  }

  @Test func everyInterleavingOfTwoRequestsAndARemovalIsSafe() throws {
    defer { cleanUp() }
    let processes = try (0..<2).map { _ in
      let process = Process()
      process.executableURL = URL(filePath: "/bin/sleep")
      process.arguments = ["120"]
      try process.run()
      return process
    }
    defer { processes.forEach { $0.terminate() } }
    let pids = processes.map(\.processIdentifier)
    let first = DeviceRegistry.connectSteps.map { Event.gate(0, $0) } + [.disconnect(0)]
    let second = DeviceRegistry.connectSteps.map { Event.gate(1, $0) }
    let removal = DeviceRegistry.removeSteps.map { Event.removal($0) }
    let orders = Self.interleavings([first, second, removal])
    #expect(orders.count == 210)
    for order in orders {
      let device = try add()
      let ended = LockIsolated<Set<ProcessIdentity>>([])
      var registry = registry
      registry.end = { identities in ended.withValue { $0.formUnion(identities) } }
      var allowed: Set<Int> = []
      var closedBeforeEnd: Set<Int> = []
      var isForgotten = false
      var hasEnded = false
      for event in order {
        switch event {
        case .gate(let gate, .confirm):
          let isAllowed = (try? registry.confirm(device.id)) != nil
          #expect(isAllowed != isForgotten, "\(order)")
          if isAllowed { allowed.insert(gate) }
        case .gate(let gate, let step):
          try registry.perform(step, device.id, process: pids[gate])
        case .disconnect(let gate):
          registry.disconnect(device.id, process: pids[gate])
          if !hasEnded { closedBeforeEnd.insert(gate) }
        case .removal(let step):
          try registry.perform(step, device.id, process: getpid())
          isForgotten = isForgotten || step == .forget
          hasEnded = hasEnded || step == .end
        }
      }
      for gate in allowed.subtracting(closedBeforeEnd) {
        #expect(ended.value.contains { $0.pid == pids[gate] }, "\(order)")
      }
    }
  }

  private static func interleavings<Element>(_ lists: [[Element]]) -> [[Element]] {
    let remaining = lists.filter { !$0.isEmpty }
    guard !remaining.isEmpty else { return [[]] }
    return remaining.indices.flatMap { index in
      var rest = remaining
      let head = rest[index].removeFirst()
      return interleavings(rest).map { [head] + $0 }
    }
  }

  private static func interleavings(
    _ first: [DeviceConnectionStep], _ second: [DeviceConnectionStep]
  ) -> [[DeviceConnectionStep]] {
    guard let head = first.first else { return [second] }
    guard let other = second.first else { return [first] }
    return interleavings(Array(first.dropFirst()), second).map { [head] + $0 }
      + interleavings(first, Array(second.dropFirst())).map { [other] + $0 }
  }

  @Test func concurrentConnectionsOfAPairedDeviceAreNeverRefused() throws {
    defer { cleanUp() }
    let device = try add()
    let registry = registry
    let refusals = LockIsolated(0)
    DispatchQueue.concurrentPerform(iterations: 3000) { index in
      let process = pid_t(4_000_000 + index)
      if (try? registry.connect(device.id, process: process)) == nil {
        refusals.withValue { $0 += 1 }
      }
      registry.disconnect(device.id, process: process)
    }
    #expect(refusals.value == 0)
  }

  @Test func concurrentConnectionsOfOneLiveProcessAreNeverRefused() throws {
    defer { cleanUp() }
    let device = try add()
    let registry = registry
    let refusals = LockIsolated(0)
    DispatchQueue.concurrentPerform(iterations: 3000) { _ in
      if (try? registry.connect(device.id, process: getpid())) == nil {
        refusals.withValue { $0 += 1 }
      }
    }
    #expect(refusals.value == 0)
  }

  @Test func removalForgetsTheDeviceBeforeEndingItsConnections() throws {
    defer { cleanUp() }
    let device = try add()
    var registry = registry
    let stillKnown = LockIsolated<Bool?>(nil)
    let observer = registry
    registry.end = { _ in stillKnown.setValue((try? observer.confirm(device.id)) != nil) }
    try registry.remove(device.id)
    #expect(stillKnown.value == false)
  }

  @Test func aFileWithWindowsLineEndingsStillLosesTheDevice() throws {
    defer { cleanUp() }
    try Data("ssh-rsa OLD a\r\n".utf8).write(to: paths.authorizedKeys)
    let device = try add()
    let added = try String(contentsOf: paths.authorizedKeys, encoding: .utf8)
    try Data(added.replacing("\r\n", with: "\n").replacing("\n", with: "\r\n").utf8).write(to: paths.authorizedKeys)
    try registry.remove(device.id)
    #expect(try String(contentsOf: paths.authorizedKeys, encoding: .utf8) == "ssh-rsa OLD a\r\n")
  }

  @Test func aRelativeLinkIsFollowedFromItsOwnFolder() throws {
    defer { cleanUp() }
    let real = paths.home.appending(path: "dotfiles/kéys")
    try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("ssh-rsa OLD a\n".utf8).write(to: real)
    let link = paths.authorizedKeys.path(percentEncoded: false)
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "../dotfiles/kéys")
    let device = try add()
    #expect(try String(contentsOf: real, encoding: .utf8).contains(device.viewKey.text))
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == "../dotfiles/kéys")
  }

  @Test func aDanglingLinkStaysALink() throws {
    defer { cleanUp() }
    let target = paths.home.appending(path: "keys")
    try FileManager.default.createSymbolicLink(at: paths.authorizedKeys, withDestinationURL: target)
    let device = try add()
    #expect(try String(contentsOf: target, encoding: .utf8).contains(device.viewKey.text))
    try registry.remove(device.id)
    #expect(!FileManager.default.fileExists(atPath: target.path(percentEncoded: false)))
    let link = try FileManager.default.destinationOfSymbolicLink(
      atPath: paths.authorizedKeys.path(percentEncoded: false))
    #expect(link == target.path(percentEncoded: false))
  }

  @Test(.timeLimit(.minutes(1)))
  func removalEndsTheProcessOfAnOpenConnection() throws {
    defer { cleanUp() }
    let device = try add()
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sleep")
    process.arguments = ["50"]
    try process.run()
    let connection = try #require(ProcessIdentity.of(process.processIdentifier))
    try registry.record(device.id, process: process.processIdentifier)
    let start = ContinuousClock.now
    try registry.remove(device.id)
    #expect(!connection.isRunning)
    #expect(ContinuousClock.now - start < .seconds(2))
  }

  @Test func aReusedProcessNumberIsLeftAlone() throws {
    defer { cleanUp() }
    let own = try #require(ProcessIdentity.of(getpid()))
    #expect(own.isRunning)
    #expect(!ProcessIdentity(pid: own.pid, startedAt: own.startedAt - 1).isRunning)
  }

  @Test func connectAndRemoveTakeTheirStepsInTheExploredOrder() throws {
    defer { cleanUp() }
    let taken = LockIsolated<[DeviceConnectionStep]>([])
    var registry = registry
    registry.end = { _ in }
    registry.observe = { step, _ in taken.withValue { $0.append(step) } }
    let device = try add()
    _ = try registry.connect(device.id, process: getpid())
    #expect(taken.value == DeviceRegistry.connectSteps)
    registry.disconnect(device.id, process: getpid())
    taken.setValue([])
    try registry.remove(device.id)
    #expect(taken.value == DeviceRegistry.removeSteps)
  }
}
