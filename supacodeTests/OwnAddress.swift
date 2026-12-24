import Darwin
import Foundation
import Testing

@testable import supacode

/// An address of this Mac at which a test listens and connects to itself. A test names it by `name`; the address itself
/// belongs in no message, log or test name.
nonisolated struct OwnAddress: Sendable {
  let name: String
  let listens: [String]
  let client: String
  /// Whether an sshd that listens by itself can be reached this way: it never lets IPv4 in at an IPv6 socket.
  var allowsListeningSSHD = true

  static let loopback = Self(name: "loopback", listens: ["127.0.0.1", "::1"], client: "127.0.0.1")
  private static let ofBothFamilies = Self(
    name: "IPv4 at an IPv6 socket", listens: ["::ffff:127.0.0.1"], client: "127.0.0.1", allowsListeningSSHD: false)
  private static let linkLocalLoopback = Self(
    name: "link-local IPv6 of the loopback", listens: ["fe80::1%lo0"], client: "fe80::1%lo0")

  /// Those this Mac has, besides its loopback. Where macOS's firewall is on, only the ones nobody else can reach,
  /// because listening at the others can make it ask the person for permission.
  static func here() async -> [Self] {
    let inside = [ofBothFamilies, linkLocalLoopback]
    guard await isFirewallOff() else { return inside }
    let names = interfaces()
    return inside
      + [
        ("LAN IPv4", names.first { $0.interface.hasPrefix("en") && isIPv4($0.address) && !isSelfAssigned($0.address) }),
        ("Tailscale IPv4", names.first { $0.interface.hasPrefix("utun") && isTailscale($0.address) }),
        ("link-local IPv6", names.first { $0.interface.hasPrefix("en") && $0.address.hasPrefix("fe80:") }),
      ].compactMap { name, found in
        found.map { Self(name: name, listens: [$0.address], client: $0.address) }
      }
  }

  static func namesHere() async -> [String] { await here().map(\.name) }

  private static func isFirewallOff() async -> Bool {
    let firewall = Process()
    firewall.executableURL = URL(filePath: "/usr/libexec/ApplicationFirewall/socketfilterfw")
    firewall.arguments = ["--getglobalstate"]
    let output = Pipe()
    firewall.standardInput = FileHandle.nullDevice
    firewall.standardOutput = output
    firewall.standardError = FileHandle.nullDevice
    guard (try? await firewall.runToExit()) != nil,
      let said = try? output.fileHandleForReading.readToEnd()
    else { return false }
    return String(bytes: said, encoding: .utf8)?.contains("State = 0") == true
  }

  private static func isIPv4(_ address: String) -> Bool { address.contains(".") }
  private static func isSelfAssigned(_ address: String) -> Bool { address.hasPrefix("169.254.") }

  /// 100.64.0.0/10
  private static func isTailscale(_ address: String) -> Bool {
    let parts = address.split(separator: ".").compactMap { Int($0) }
    return parts.count == 4 && parts[0] == 100 && (64..<128).contains(parts[1])
  }

  private static func interfaces() -> [(interface: String, address: String)] {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0, let first else { return [] }
    defer { freeifaddrs(first) }
    return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { found in
      let entry = found.pointee
      guard let place = entry.ifa_addr,
        entry.ifa_flags & UInt32(IFF_RUNNING) != 0,
        [AF_INET, AF_INET6].contains(Int32(place.pointee.sa_family))
      else { return nil }
      var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      let length = socklen_t(place.pointee.sa_len)
      guard getnameinfo(place, length, &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
      return (String(cString: entry.ifa_name), String(cString: text))
    }
  }
}

/// A socket made from the text of an address. Nothing here says the address when it fails.
nonisolated enum AddressSocket {
  /// An IPv6 one takes IPv4 too, where its address allows that.
  static func listening(at address: String, _ port: UInt16) throws -> Int32 {
    try open(address, port) { listener, place in
      var turnedOn: Int32 = 1
      var turnedOff: Int32 = 0
      let size = socklen_t(MemoryLayout<Int32>.size)
      setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &turnedOn, size)
      if place.ai_family == AF_INET6 { setsockopt(listener, IPPROTO_IPV6, IPV6_V6ONLY, &turnedOff, size) }
      return bind(listener, place.ai_addr, place.ai_addrlen) == 0 && listen(listener, 16) == 0
    }
  }

  static func connected(to address: String, _ port: UInt16) throws -> Int32 {
    try open(address, port) { connect($0, $1.ai_addr, $1.ai_addrlen) == 0 }
  }

  static func port(of socket: Int32) -> UInt16 {
    var name = sockaddr_storage()
    var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
    _ = withUnsafeMutablePointer(to: &name) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(socket, $0, &length) }
    }
    return withUnsafeBytes(of: name) { UInt16(bigEndian: $0.loadUnaligned(fromByteOffset: 2, as: UInt16.self)) }
  }

  private static func open(
    _ address: String, _ port: UInt16, _ use: (Int32, addrinfo) -> Bool
  ) throws -> Int32 {
    var hints = addrinfo()
    hints.ai_socktype = SOCK_STREAM
    hints.ai_flags = AI_NUMERICHOST
    var found: UnsafeMutablePointer<addrinfo>?
    let isAddress = getaddrinfo(address, String(port), &hints, &found) == 0
    defer { freeaddrinfo(found) }
    try #require(isAddress)
    let place = try #require(found).pointee
    let descriptor = socket(place.ai_family, SOCK_STREAM, 0)
    let isUsable = use(descriptor, place)
    if !isUsable { close(descriptor) }
    try #require(isUsable)
    return descriptor
  }
}
