import Darwin
import Foundation

/// The keepalive timer macOS keeps for the TCP connection a gate runs on. It changes whenever a packet arrives from the
/// other side, a bare acknowledgement too. Once this Mac has sent something to a device that is gone, it also changes
/// about every two seconds with nothing arriving, which mostly delays a gate's end and never brings it before a whole
/// limit of silence. Measured on macOS 27.3, documented nowhere.
nonisolated struct DeviceConnectionTimer {
  nonisolated struct Socket: Equatable {
    /// Which socket of the kernel this is. Several descriptors of a process can be one socket.
    var handle: UInt64
    var ends: Ends
    var timer: Int32
  }

  /// Nil for a process this user can't look into, as the one of root above a user's sshd.
  var sockets: (pid_t) -> [Socket]? = Socket.open
  var parent: (pid_t) -> pid_t? = { ProcessIdentity.info($0)?.kp_eproc.e_ppid }

  /// Looks from the process up to the first one that holds the connection. Nil unless exactly one socket there is it,
  /// under however many descriptors: an sshd that launchd handed the connection has two.
  func read(_ ends: Ends, from process: pid_t) -> Int32? {
    var next: pid_t? = process
    while let process = next, process > 1, let open = sockets(process) {
      let found = open.filter { $0.ends == ends }
      if let first = found.first {
        let isOne = found.count == 1 || (first.handle != 0 && found.allSatisfy { $0.handle == first.handle })
        return isOne ? first.timer : nil
      }
      next = parent(process)
    }
    return nil
  }
}

nonisolated extension DeviceConnectionTimer {
  /// Both ends of a TCP connection. An IPv4 address is kept the way IPv6 writes it, a link-local one without its zone.
  nonisolated struct Ends: Equatable {
    private var far: [UInt8]
    private var farPort: UInt16
    private var near: [UInt8]
    private var nearPort: UInt16

    init?(sshConnection: String?) {
      let words = (sshConnection ?? "").split(separator: " ").map(String.init)
      guard words.count == 4, let far = Self.address(words[0]), let farPort = UInt16(words[1]),
        let near = Self.address(words[2]), let nearPort = UInt16(words[3])
      else { return nil }
      (self.far, self.farPort, self.near, self.nearPort) = (far, farPort, near, nearPort)
    }

    fileprivate init(_ info: in_sockinfo) {
      let isOld = info.insi_vflag & UInt8(INI_IPV4) != 0
      far = isOld ? Self.address(info.insi_faddr.ina_46.i46a_addr4) : Self.address(info.insi_faddr.ina_6)
      near = isOld ? Self.address(info.insi_laddr.ina_46.i46a_addr4) : Self.address(info.insi_laddr.ina_6)
      farPort = UInt16(bigEndian: UInt16(truncatingIfNeeded: info.insi_fport))
      nearPort = UInt16(bigEndian: UInt16(truncatingIfNeeded: info.insi_lport))
    }

    private static func address(_ text: String) -> [UInt8]? {
      var old = in_addr()
      if inet_pton(AF_INET, text, &old) == 1 { return address(old) }
      var new = in6_addr()
      return inet_pton(AF_INET6, String(text.prefix { $0 != "%" }), &new) == 1 ? address(new) : nil
    }

    private static func address(_ address: in_addr) -> [UInt8] {
      [UInt8](repeating: 0, count: 10) + [0xff, 0xff] + withUnsafeBytes(of: address) { Array($0) }
    }

    /// macOS keeps the zone of a link-local address in its second pair of bytes.
    private static func address(_ address: in6_addr) -> [UInt8] {
      var bytes = withUnsafeBytes(of: address) { Array($0) }
      if bytes[0] == 0xfe, bytes[1] & 0xc0 == 0x80 { bytes.replaceSubrange(2..<4, with: [0, 0]) }
      return bytes
    }
  }
}

nonisolated extension DeviceConnectionTimer.Socket {
  static func open(by process: pid_t) -> [Self]? {
    guard ProcessIdentity.isOwn(process) else { return nil }
    return UnixSocket.descriptors(of: process).compactMap { Self(process, $0) }
  }

  private init?(_ process: pid_t, _ descriptor: Int32) {
    var info = socket_fdinfo()
    let size = Int32(MemoryLayout<socket_fdinfo>.size)
    guard proc_pidfdinfo(process, descriptor, PROC_PIDFDSOCKETINFO, &info, size) == size,
      info.psi.soi_kind == Int32(SOCKINFO_TCP)
    else { return nil }
    let connection = info.psi.soi_proto.pri_tcp
    self.init(
      handle: info.psi.soi_so, ends: DeviceConnectionTimer.Ends(connection.tcpsi_ini), timer: connection.tcpsi_timer.2)
  }
}
