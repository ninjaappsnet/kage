import CryptoKit
import Darwin
import Foundation

nonisolated struct DevicePairingWindow: Codable, Equatable, Sendable {
  nonisolated struct Request: Codable, Equatable, Sendable {
    var name: String
    var viewKey: DeviceKey
    var typingKey: DeviceKey
    var receivedAt: Date
  }

  var id: UUID
  var pairingKey: DeviceKey
  var expiresAt: Date
  var requests: [Request]
}

nonisolated enum DevicePairingProblem: LocalizedError, Equatable, Sendable {
  case remoteLoginOff
  case noHostKeys
  case noAddresses
  case noWindow
  case windowClosed
  case tooManyRequests
  case wrongCode
  case sharedCode

  var errorDescription: String? {
    switch self {
    case .remoteLoginOff: "Remote Login is off on this Mac. Turn it on in System Settings → General → Sharing."
    case .noHostKeys: "This Mac has no SSH host key Kage can show."
    case .noAddresses: "This Mac has no network address a device could reach."
    case .noWindow: "There's no pairing window with that id."
    case .windowClosed: "That pairing window has closed."
    case .tooManyRequests: "That pairing window has had too many requests."
    case .wrongCode: "No device in that pairing window shows that code."
    case .sharedCode: "More than one device shows that code. Start pairing again."
    }
  }
}

nonisolated struct DevicePairingHost: Equatable, Sendable {
  var macName: String
  var user: String
  var port: Int
  var addresses: [String]
  var hostKeys: [String]
}

nonisolated struct DevicePairing: Sendable {
  static let lifetime: Duration = .seconds(300)
  static let mostRequests = 5

  let registry: DeviceRegistry
  var now: @Sendable () -> Date = { Date() }
  var makeKey: @Sendable () -> Data = { P256.Signing.PrivateKey().rawRepresentation }
  var makeID: @Sendable () -> UUID = { UUID() }
  var requestCap = DevicePairing.mostRequests
  var isRemoteLoginOn: @Sendable (Int) -> Bool = { DevicePairingHostInfo.remoteLoginEnabled(port: $0) }

  private var paths: DevicePaths { registry.paths }

  func start(host: DevicePairingHost, cliPath: String) throws -> DevicePairingInvite {
    try sweep()
    guard DeviceAuthorizedKeys.isSafe(cliPath: cliPath) else { throw DeviceRegistryProblem.unsafeCLIPath }
    guard isRemoteLoginOn(host.port) else { throw DevicePairingProblem.remoteLoginOff }
    let hostKeys = Array(
      host.hostKeys.compactMap(DevicePairingHostInfo.hostKey(line:)).prefix(DevicePairingInvite.mostHostKeys))
    guard !hostKeys.isEmpty else { throw DevicePairingProblem.noHostKeys }
    guard !host.addresses.isEmpty else { throw DevicePairingProblem.noAddresses }
    let key = makeKey()
    let pairingKey = DeviceKey(publicKey: try P256.Signing.PrivateKey(rawRepresentation: key).publicKey)
    let opened = Date(timeIntervalSince1970: now().timeIntervalSince1970.rounded(.down))
    let window = DevicePairingWindow(
      id: makeID(), pairingKey: pairingKey,
      expiresAt: opened + TimeInterval(Self.lifetime.components.seconds), requests: [])
    try registry.locked {
      let windows = try settled().open
      try save(windows + [window])
      do {
        try registry.prependToAuthorizedKeys(Data(DevicePairingLine.line(window, cliPath: cliPath).utf8))
      } catch {
        try save(windows)
        throw error
      }
    }
    return DevicePairingInvite(
      id: window.id, key: key, macName: host.macName, user: host.user, port: host.port,
      addresses: Array(host.addresses.prefix(DevicePairingInvite.mostAddresses)), hostKeys: hostKeys,
      expiresAt: window.expiresAt)
  }

  func receive(_ request: DevicePairingRequest, window id: UUID) throws {
    try registry.locked {
      var (windows, closed) = try settled()
      guard let index = windows.firstIndex(where: { $0.id == id }) else { throw Self.missing(id, closed) }
      let requests = windows[index].requests
      guard !requests.contains(where: { $0.viewKey == request.view && $0.typingKey == request.typing }) else { return }
      guard requests.count < requestCap else { throw DevicePairingProblem.tooManyRequests }
      windows[index].requests.append(
        DevicePairingWindow.Request(
          name: request.name, viewKey: request.view, typingKey: request.typing, receivedAt: now()))
      try save(windows)
    }
  }

  func confirm(_ id: UUID, code: String, cliPath: String) throws -> PairedDevice {
    try registry.locked {
      let (windows, closed) = try settled()
      guard let window = windows.first(where: { $0.id == id }) else { throw Self.missing(id, closed) }
      let matching = window.requests.filter {
        DevicePairingCode.code(pairingID: id, view: $0.viewKey, typing: $0.typingKey) == code
      }
      guard let request = matching.first else { throw DevicePairingProblem.wrongCode }
      guard matching.count == 1 else { throw DevicePairingProblem.sharedCode }
      try DeviceRegistry.validate(
        name: request.name, viewKey: request.viewKey, typingKey: request.typingKey, cliPath: cliPath)
      let paired = try registry.devices().first {
        $0.viewKey == request.viewKey && $0.typingKey == request.typingKey
      }
      let device =
        paired
        ?? PairedDevice(
          id: UUID(), name: request.name, viewKey: request.viewKey, typingKey: request.typingKey, addedAt: now())
      try save(windows.filter { $0.id != id })
      do {
        try registry.insert(device, cliPath: cliPath) { DevicePairingLine.removing(from: $0) { $0 == id } }
      } catch {
        try save(windows)
        throw error
      }
      return device
    }
  }

  func cancel(_ id: UUID) throws {
    try registry.locked {
      let (windows, closed) = try settled()
      guard windows.contains(where: { $0.id == id }) else {
        if closed.contains(id) { return }
        throw DevicePairingProblem.noWindow
      }
      try save(windows.filter { $0.id != id })
      try registry.editAuthorizedKeys { DevicePairingLine.removing(from: $0) { $0 == id } }
    }
  }

  func sweep() throws {
    guard try hasAnythingToSweep() else { return }
    try registry.locked { _ = try settled() }
  }

  func windows() throws -> [DevicePairingWindow] {
    let moment = now()
    return try load().filter { moment < $0.expiresAt }
  }

  private static func missing(_ id: UUID, _ closed: Set<UUID>) -> DevicePairingProblem {
    closed.contains(id) ? .windowClosed : .noWindow
  }

  private func hasAnythingToSweep() throws -> Bool {
    let windows = try load()
    let moment = now()
    if windows.contains(where: { moment >= $0.expiresAt }) { return true }
    guard let keys = try registry.readIfPresent(paths.authorizedKeys) else { return false }
    return !DevicePairingLine.windowIDs(in: keys).isSubset(of: Set(windows.map(\.id)))
  }

  private func settled() throws -> (open: [DevicePairingWindow], closed: Set<UUID>) {
    let windows = try load()
    let moment = now()
    let open = windows.filter { moment < $0.expiresAt }
    let closed = Set(windows.map(\.id)).subtracting(open.map(\.id))
    if !closed.isEmpty { try save(open) }
    let kept = Set(open.map(\.id))
    try registry.editAuthorizedKeys { DevicePairingLine.removing(from: $0) { !kept.contains($0) } }
    return (open, closed)
  }

  private func load() throws -> [DevicePairingWindow] {
    guard let data = try registry.readIfPresent(paths.pairing) else { return [] }
    return try JSONDecoder().decode([DevicePairingWindow].self, from: data)
  }

  private func save(_ windows: [DevicePairingWindow]) throws {
    guard !windows.isEmpty else {
      if try registry.readIfPresent(paths.pairing) != nil { try FileManager.default.removeItem(at: paths.pairing) }
      return
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try registry.makeFolder(paths.folder)
    try PrivateFile.replace(paths.pairing, with: try encoder.encode(windows))
  }
}

nonisolated enum DevicePairingLine {
  static let markerPrefix = "kage-pairing-"

  static func line(_ window: DevicePairingWindow, cliPath: String) -> String {
    let id = window.id.uuidString.lowercased()
    let command = "'\(cliPath)' host gate --pairing \(id)"
    return "restrict,expiry-time=\"\(expiry(window.expiresAt))\",command=\"\(command)\" \(window.pairingKey.text) "
      + "\(markerPrefix)\(id)\n"
  }

  static func expiry(_ date: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    let fields = [
      (parts.year, 4), (parts.month, 2), (parts.day, 2), (parts.hour, 2), (parts.minute, 2), (parts.second, 2),
    ]
    return fields.map { value, width in
      let digits = String(value ?? 0)
      return String(repeating: "0", count: max(0, width - digits.count)) + digits
    }.joined() + "Z"
  }

  static func windowIDs(in contents: Data) -> Set<UUID> {
    var ids: Set<UUID> = []
    _ = DeviceAuthorizedKeys.keeping(in: contents) { text in
      if let id = windowID(of: text) { ids.insert(id) }
      return true
    }
    return ids
  }

  static func removing(from contents: Data, where removes: (UUID) -> Bool) -> Data {
    DeviceAuthorizedKeys.keeping(in: contents) { text in windowID(of: text).map { !removes($0) } ?? true }
  }

  private static func windowID(of line: Data.SubSequence) -> UUID? {
    guard let space = line.lastIndex(of: UInt8(ascii: " ")) else { return nil }
    guard let marker = String(bytes: line[line.index(after: space)...], encoding: .utf8),
      marker.hasPrefix(markerPrefix)
    else { return nil }
    return UUID(uuidString: String(marker.dropFirst(markerPrefix.count)))
  }
}

nonisolated extension DevicePaths {
  var pairing: URL { folder.appending(path: "device-pairing.json") }
}

nonisolated enum DevicePairingHostInfo {
  static let hostKeyFiles = ["ssh_host_ed25519_key.pub", "ssh_host_ecdsa_key.pub"]

  static func remoteLoginEnabled(port: Int) -> Bool {
    guard let port = UInt16(exactly: port) else { return false }
    let descriptor = socket(AF_INET, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let started = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    if started == 0 { return true }
    guard errno == EINPROGRESS else { return false }
    var waiting = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
    guard poll(&waiting, 1, 500) == 1 else { return false }
    var failure: Int32 = 0
    var length = socklen_t(MemoryLayout<Int32>.size)
    guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &failure, &length) == 0 else { return false }
    return failure == 0
  }

  static func hostKeys(in folder: URL = URL(filePath: "/etc/ssh", directoryHint: .isDirectory)) -> [String] {
    hostKeyFiles.compactMap { hostKey(file: folder.appending(path: $0)) }
  }

  static func hostKey(file: URL) -> String? {
    (try? String(contentsOf: file, encoding: .utf8)).flatMap(hostKey(line:))
  }

  static func hostKey(line: String) -> String? {
    let parts = line.split(whereSeparator: \.isWhitespace)
    guard parts.count >= 2, DevicePairingInvite.hostKeyTypes.contains(String(parts[0])),
      Data(base64Encoded: String(parts[1])) != nil
    else { return nil }
    return "\(parts[0]) \(parts[1])"
  }

  static func addresses() -> [String] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let first = list else { return [] }
    defer { freeifaddrs(list) }
    var found: [String] = []
    for entry in sequence(first: first, next: { $0.pointee.ifa_next }).map(\.pointee) {
      guard let address = entry.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
        entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0
      else { continue }
      var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard
        getnameinfo(address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST)
          == 0
      else { continue }
      guard let text = String(bytes: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, encoding: .utf8),
        !text.hasPrefix("169.254."), !found.contains(text)
      else { continue }
      found.append(text)
    }
    let tailscale = found.filter(isTailscale)
    return Array((tailscale + found.filter { !isTailscale($0) }).prefix(DevicePairingInvite.mostAddresses))
  }

  static func macName() -> String {
    let name = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    let printable = String(String.UnicodeScalarView(name.unicodeScalars.filter { !DeviceGateWord.isControl($0) }))
    return String(printable.prefix(DevicePairingInvite.longestText))
  }

  private static func isTailscale(_ address: String) -> Bool {
    let octets = address.split(separator: ".").compactMap { Int($0) }
    return octets.count == 4 && octets[0] == 100 && (64...127).contains(octets[1])
  }
}
