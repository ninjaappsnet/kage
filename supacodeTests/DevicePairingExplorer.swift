import CryptoKit
import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated struct PairingExplorer {
  enum Phone: String, CaseIterable, Hashable, Sendable {
    case phone
    case stranger
    case collider
  }

  enum Action: Hashable, Sendable {
    case start(Int)
    case connect(Int, Phone)
    case submit(Int, Phone, keepInFlight: Bool)
    case confirm(Int)
    case mistype(Int)
    case cancel(Int)
    case expire(Int)
    case sweep
  }

  struct Flight: Hashable, Sendable {
    var window: Int
    var phone: Phone
  }

  struct Ghost: Hashable, Sendable {
    var clock = 0
    var startedAt: [Int: Int] = [:]
    var closed: Set<Int> = []
    var inFlight: Set<Flight> = []
    var sends = 0
    var shown: Set<Int> = []

    func isExpired(_ window: Int) -> Bool {
      startedAt[window].map { clock >= $0 + PairingExplorer.lifetime } ?? false
    }

    func isOpen(_ window: Int) -> Bool {
      startedAt[window] != nil && !closed.contains(window) && !isExpired(window)
    }
  }

  struct Observation: Hashable, Sendable {
    var lines: [Int: String] = [:]
    var requests: [Int: Set<String>] = [:]
    var devices: Set<String> = []
    var stored: Set<Int> = []
  }

  struct Node: Sendable {
    var ghost: Ghost
    var files: [URL: Data?]
  }

  struct Key: Hashable {
    var ghost: Ghost
    var observation: Observation
  }

  static let lifetime = 300
  static let windows = [0, 1]
  static let mostSends = 3
  static let requestCap = 2
  static let cliPath = "/opt/kage"
  static let base = Date(timeIntervalSince1970: 1_800_000_000)
  static let windowIDs = [
    UUID(uuidString: "69b24c64-d90f-46c9-bd23-11ea614e34c6")!,
    UUID(uuidString: "3223ac73-2827-4def-857a-3e7171bc0439")!,
  ]
  static let foreignLine = Data(
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakeKeyOfSomeoneElseForTheExplorer someone@else".utf8)
  static let hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"

  static func point(_ rest: String) -> DeviceKey {
    DeviceKey("ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBB" + rest)!
  }

  static let keys: [Phone: (view: DeviceKey, typing: DeviceKey)] = [
    .phone: (
      point("PpVj7q4j/7uYZhJO7T7eG+i7fFvol595GKE1XvrI17wtF0NeKDFG8nfq5+fKXDsKCsIBK+83TdWUleW2HJwOMw="),
      point("NsOEBcUw8CmxQ5VoZvC8rquixe7zlHm4gw0N0a8QelsO1tG+P96QyJuhYtXTujyVOhhIo/Cp1WfAE7DlnfEiIc=")
    ),
    .collider: (
      point("BspG1ov7I/+lLKGAQdOaAsN3lKHjLnokJifgRQtW44EOSJQQtKprLqBucjHKtvrIUyf36Kv9rXT5TQp8rVr0HI="),
      point("LNjFPnB24kKU4njfHTeiInS/Or+6wifqOYW/phG1wjlBvNM+Su3kcJzGwl1GZv6Gr710DxZAcK+ciF33YK3p0E=")
    ),
    .stranger: (
      point("NUnR4K5iYWb6aLWS8GWM5+1GDmBF/HlzLTosXjRPpGWsxD0dCz2hWJK/oQYk+QYjz1fKzntTJcfFyVuI3DqHNE="),
      point("MD9TJZZYDV739dEWGe1U38inBu7EIgj0qlOZsx2FnJ/3vDsMfmCe39AyELy/6rFwf4nL8dO1x7oz9k4hMn5MNY=")
    ),
  ]

  let paths: DevicePaths
  let pairingKeys: [Data]
  let pairingPublicKeys: [DeviceKey]
  var outcomes: Set<String> = []
  var failures: [String] = []
  var visited = 0

  init(home: URL) {
    paths = DevicePaths(home: home)
    let made = Self.windows.map { _ in P256.Signing.PrivateKey() }
    pairingKeys = made.map(\.rawRepresentation)
    pairingPublicKeys = made.map { DeviceKey(publicKey: $0.publicKey) }
  }

  static func code(_ window: Int, _ phone: Phone) -> String {
    let keys = keys[phone]!
    return DevicePairingCode.code(pairingID: windowIDs[window], view: keys.view, typing: keys.typing)
  }

  static func name(_ phone: Phone, _ window: Int) -> String { "\(phone.rawValue)-\(window)" }

  static func request(_ phone: Phone, _ window: Int) -> DevicePairingRequest {
    let keys = keys[phone]!
    return DevicePairingRequest(name: name(phone, window), view: keys.view, typing: keys.typing)
  }

  static func expiry(_ date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    let numbers = [parts.year!, parts.month!, parts.day!, parts.hour!, parts.minute!, parts.second!]
    return String(
      format: "%04d%02d%02d%02d%02d%02dZ", numbers[0], numbers[1], numbers[2], numbers[3], numbers[4], numbers[5])
  }

  func expectedLine(_ window: Int, startedAt: Int) -> String {
    let id = Self.windowIDs[window].uuidString.lowercased()
    let key = pairingPublicKeys[window]
    let expiresAt = Self.base + TimeInterval(startedAt + Self.lifetime)
    return "restrict,expiry-time=\"\(Self.expiry(expiresAt))\",command=\"'\(Self.cliPath)' host gate --pairing \(id)\" "
      + "\(key.text) kage-pairing-\(id)"
  }

  func pairing(_ ghost: Ghost, window: Int = 0) -> DevicePairing {
    var pairing = DevicePairing(registry: DeviceRegistry(paths: paths))
    let now = Self.base + TimeInterval(ghost.clock)
    let key = pairingKeys[window]
    let id = Self.windowIDs[window]
    pairing.now = { now }
    pairing.makeKey = { key }
    pairing.makeID = { id }
    pairing.requestCap = Self.requestCap
    pairing.isRemoteLoginOn = { _ in true }
    return pairing
  }

  var tracked: [URL] { [paths.registry, paths.pairing, paths.authorizedKeys] }

  static func contents(of url: URL) -> Data? {
    guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
    return try? Data(contentsOf: url)
  }

  func snapshot() -> [URL: Data?] {
    Dictionary(uniqueKeysWithValues: tracked.map { ($0, Self.contents(of: $0)) })
  }

  func restore(_ files: [URL: Data?]) throws {
    for (url, data) in files {
      let current = Self.contents(of: url)
      guard current != data else { continue }
      if let data {
        try data.write(to: url)
        chmod(url.path(percentEncoded: false), 0o600)
      } else if current != nil {
        try FileManager.default.removeItem(at: url)
      }
    }
  }

  func observe(into failures: inout [String]) -> Observation {
    var observation = Observation()
    let keysData = Self.contents(of: paths.authorizedKeys) ?? Data()
    if Data(keysData.suffix(Self.foreignLine.count)) != Self.foreignLine {
      failures.append("the foreign line did not survive")
    }
    let keysText = String(bytes: keysData, encoding: .utf8) ?? ""
    for line in keysText.split(separator: "\n") where line.contains("kage-pairing-") {
      guard
        let window = Self.windows.first(where: {
          line.hasSuffix(" kage-pairing-" + Self.windowIDs[$0].uuidString.lowercased())
        })
      else {
        failures.append("a pairing line for no window: \(line)")
        continue
      }
      if observation.lines[window] != nil { failures.append("two lines for window \(window)") }
      observation.lines[window] = String(line)
    }
    if let data = Self.contents(of: paths.pairing) {
      guard let stored = try? JSONDecoder().decode([DevicePairingWindow].self, from: data) else {
        failures.append("the pairing state does not decode")
        return observation
      }
      for window in stored {
        guard let index = Self.windowIDs.firstIndex(of: window.id) else {
          failures.append("a stored window that was never started")
          continue
        }
        observation.stored.insert(index)
        observation.requests[index] = Set(window.requests.map(\.name))
        for request in window.requests {
          guard let phone = Phone.allCases.first(where: { Self.name($0, index) == request.name }),
            Self.keys[phone]!.view == request.viewKey, Self.keys[phone]!.typing == request.typingKey
          else {
            failures.append("window \(index) holds a request no phone sent to it: \(request.name)")
            continue
          }
        }
      }
    }
    let devices = (try? DeviceRegistry(paths: paths).devices()) ?? []
    for device in devices {
      observation.devices.insert(device.name)
      let phone = Self.keys[.phone]!
      if device.viewKey != phone.view || device.typingKey != phone.typing {
        failures.append("device \(device.name) is not the real phone")
      }
      let markers = DeviceAccess.allCases.map { " kage-device:\(device.id.uuidString.lowercased()):\($0.rawValue)" }
      for marker in markers where keysText.split(separator: "\n").count(where: { $0.hasSuffix(marker) }) != 1 {
        failures.append("device \(device.name) doesn't have exactly one line ending in\(marker)")
      }
    }
    return observation
  }

  static func actions(_ ghost: Ghost) -> [Action] {
    var actions: [Action] = [.sweep]
    for window in windows {
      guard ghost.startedAt[window] != nil else {
        actions.append(.start(window))
        continue
      }
      actions += [.mistype(window), .cancel(window)]
      if ghost.shown.contains(window) { actions.append(.confirm(window)) }
      if !ghost.isExpired(window) { actions.append(.expire(window)) }
      if ghost.sends < mostSends {
        actions += Phone.allCases.map { .connect(window, $0) }
      }
    }
    for flight in ghost.inFlight {
      actions += [true, false].map { .submit(flight.window, flight.phone, keepInFlight: $0) }
    }
    return actions
  }

  func outcome(of body: () throws -> Void) -> String {
    do {
      try body()
      return "ok"
    } catch let problem as DevicePairingProblem {
      return "\(problem)"
    } catch let problem as DeviceRegistryProblem {
      return "\(problem)"
    } catch {
      return "error \(error)"
    }
  }

  mutating func perform(_ action: Action, _ ghost: inout Ghost, before: Observation) -> String {
    let callsPairing: Bool
    var result = "ok"
    switch action {
    case .start(let window):
      ghost.clock += 1
      ghost.startedAt[window] = ghost.clock
      let pairing = pairing(ghost, window: window)
      let host = DevicePairingHost(
        macName: "Mac", user: "me", port: 22, addresses: ["100.64.0.1"], hostKeys: [Self.hostKey])
      result = outcome { _ = try pairing.start(host: host, cliPath: Self.cliPath) }
      callsPairing = true
    case .connect(let window, let phone):
      let expiresAt = ghost.startedAt[window]! + Self.lifetime
      if before.lines[window] != nil, ghost.clock < expiresAt {
        ghost.inFlight.insert(Flight(window: window, phone: phone))
        result = "connected"
      } else {
        result = "sshd refused"
      }
      ghost.sends += 1
      callsPairing = false
    case .submit(let window, let phone, let keep):
      if !keep { ghost.inFlight.remove(Flight(window: window, phone: phone)) }
      let pairing = pairing(ghost)
      result = outcome { try pairing.receive(Self.request(phone, window), window: Self.windowIDs[window]) }
      if result == "ok", phone == .phone { ghost.shown.insert(window) }
      callsPairing = true
    case .confirm(let window):
      let pairing = pairing(ghost)
      result = outcome {
        _ = try pairing.confirm(Self.windowIDs[window], code: Self.code(window, .phone), cliPath: Self.cliPath)
      }
      if result == "ok" { ghost.closed.insert(window) }
      callsPairing = true
    case .mistype(let window):
      let codes = Set(Phone.allCases.map { Self.code(window, $0) })
      let wrong = (0..<10).map { String(repeating: String($0), count: 6) }.first { !codes.contains($0) }!
      let pairing = pairing(ghost)
      result = outcome { _ = try pairing.confirm(Self.windowIDs[window], code: wrong, cliPath: Self.cliPath) }
      callsPairing = true
    case .cancel(let window):
      let pairing = pairing(ghost)
      result = outcome { try pairing.cancel(Self.windowIDs[window]) }
      if result == "ok" { ghost.closed.insert(window) }
      callsPairing = true
    case .expire(let window):
      ghost.clock = max(ghost.clock, ghost.startedAt[window]! + Self.lifetime)
      callsPairing = false
    case .sweep:
      let pairing = pairing(ghost)
      result = outcome { try pairing.sweep() }
      callsPairing = true
    }
    if callsPairing {
      for window in Self.windows where ghost.isExpired(window) { ghost.closed.insert(window) }
    }
    return result
  }

  func expected(_ action: Action, _ ghost: Ghost, _ observation: Observation) -> Set<String>? {
    switch action {
    case .start: return ["ok"]
    case .submit(let window, let phone, _):
      guard ghost.isOpen(window) else { return ["windowClosed", "noWindow"] }
      let held = observation.requests[window] ?? []
      if held.contains(Self.name(phone, window)) || held.count < Self.requestCap { return ["ok"] }
      return ["tooManyRequests"]
    case .confirm(let window):
      guard ghost.isOpen(window) else { return ["windowClosed", "noWindow"] }
      let held = observation.requests[window] ?? []
      let matching = [Phone.phone, .collider].filter { held.contains(Self.name($0, window)) }
      if matching.count > 1 { return ["sharedCode"] }
      return ["ok"]
    case .mistype(let window):
      return ghost.isOpen(window) ? ["wrongCode"] : ["windowClosed", "noWindow"]
    case .cancel(let window):
      if ghost.closed.contains(window) { return ["noWindow"] }
      return ["ok"]
    case .sweep: return ["ok"]
    case .connect, .expire: return nil
    }
  }

  struct Step {
    var action: Action
    var result: String
    var before: Ghost
    var old: Observation
    var after: Ghost
    var new: Observation

    var name: String { "\(action) -> \(result)" }
  }

  func check(_ step: Step) -> [String] {
    var problems: [String] = []
    if let expected = expected(step.action, step.before, step.old), !expected.contains(step.result) {
      problems.append("\(step.name): expected \(expected.sorted())")
    }
    if !step.old.devices.isSubset(of: step.new.devices) { problems.append("\(step.name): a device disappeared") }
    if step.new.devices.count > 1 {
      problems.append("\(step.name): one phone is listed as \(step.new.devices.sorted())")
    }
    if case .confirm = step.action, step.result == "ok", step.new.devices.isEmpty {
      problems.append("\(step.name): confirmed without adding the phone")
    }
    let added = step.new.devices.subtracting(step.old.devices)
    if !added.isEmpty {
      guard case .confirm(let window) = step.action, step.before.isOpen(window),
        added == [Self.name(.phone, window)]
      else {
        problems.append("\(step.name): added \(added.sorted()) without the real phone's code typed while open")
        return problems
      }
    }
    for window in Self.windows {
      problems += requestProblems(window, step) + lineProblems(window, step)
    }
    return problems
  }

  func requestProblems(_ window: Int, _ step: Step) -> [String] {
    var problems: [String] = []
    let devices = step.new.devices.filter { $0.hasSuffix("-\(window)") }
    if devices.count > 1 { problems.append("\(step.name): window \(window) added \(devices.sorted())") }
    let requests = step.new.requests[window] ?? []
    if requests.count > Self.requestCap {
      problems.append("\(step.name): window \(window) holds more than \(Self.requestCap) requests")
    }
    guard !step.before.isOpen(window) else { return problems }
    if !requests.isSubset(of: step.old.requests[window] ?? []) {
      problems.append("\(step.name): window \(window) took a request after it closed")
    }
    if devices != step.old.devices.filter({ $0.hasSuffix("-\(window)") }) {
      problems.append("\(step.name): window \(window) changed its devices after it closed")
    }
    return problems
  }

  func lineProblems(_ window: Int, _ step: Step) -> [String] {
    var problems: [String] = []
    guard let startedAt = step.after.startedAt[window], !step.after.closed.contains(window) else {
      if step.new.lines[window] != nil { problems.append("\(step.name): window \(window) kept its line after closing") }
      if step.new.stored.contains(window) {
        problems.append("\(step.name): window \(window) kept its state after closing")
      }
      return problems
    }
    if step.new.lines[window] != expectedLine(window, startedAt: startedAt) {
      problems.append("\(step.name): window \(window) line is \(step.new.lines[window] ?? "missing")")
    }
    if !step.new.stored.contains(window) { problems.append("\(step.name): open window \(window) lost its state") }
    return problems
  }

  static func explored(home: URL) async throws -> PairingExplorer {
    try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        var explorer = PairingExplorer(home: home)
        continuation.resume(with: Result { try explorer.explore() }.map { explorer })
      }
    }
  }

  mutating func explore() throws {
    try FileManager.default.createDirectory(at: paths.sshFolder, withIntermediateDirectories: true)
    try Self.foreignLine.write(to: paths.authorizedKeys)
    var throwaway: [String] = []
    let first = Ghost()
    var seen: Set<Key> = [Key(ghost: first, observation: observe(into: &throwaway))]
    var queue = [Node(ghost: first, files: snapshot())]
    var index = 0
    while index < queue.count {
      let node = queue[index]
      index += 1
      for action in Self.actions(node.ghost) {
        try restore(node.files)
        var problems: [String] = []
        let old = observe(into: &problems)
        var ghost = node.ghost
        let result = perform(action, &ghost, before: old)
        let new = observe(into: &problems)
        problems += check(Step(action: action, result: result, before: node.ghost, old: old, after: ghost, new: new))
        outcomes.insert(Self.label(action, result, old: old, new: new))
        failures += problems
        if failures.count > 20 { return }
        if seen.insert(Key(ghost: ghost, observation: new)).inserted {
          queue.append(Node(ghost: ghost, files: snapshot()))
        }
      }
    }
    visited = seen.count
  }

  static func label(_ action: Action, _ result: String, old: Observation, new: Observation) -> String {
    switch action {
    case .start: "start \(result)"
    case .connect: result
    case .submit: "submit \(result)"
    case .confirm: old.devices.isEmpty && !new.devices.isEmpty ? "confirm added" : "confirm \(result)"
    case .mistype: "mistype \(result)"
    case .cancel: new.lines.count < old.lines.count ? "cancel closed" : "cancel \(result)"
    case .expire: "expire"
    case .sweep: new.lines.count < old.lines.count ? "sweep closed" : "sweep \(result)"
    }
  }
}
