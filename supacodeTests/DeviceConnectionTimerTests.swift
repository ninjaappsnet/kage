import Darwin
import Foundation
import Testing

@testable import supacode

extension DeviceConnectionSilenceTests {
  private typealias Ends = DeviceConnectionTimer.Ends
  private typealias Socket = DeviceConnectionTimer.Socket

  private static let connection = "100.64.0.9 50000 100.64.0.1 22"

  private static func ends(_ text: String = connection) throws -> Ends { try #require(Ends(sshConnection: text)) }

  /// The gate is 40, a shell 30, the user's sshd 20 and root's sshd 10. A process that isn't named can't be read.
  private static func read(_ sockets: [pid_t: [Socket]], asked: (pid_t) -> Void = { _ in }) throws -> Int32? {
    try withoutActuallyEscaping(asked) { asked in
      DeviceConnectionTimer(
        sockets: { process in
          asked(process)
          return sockets[process]
        }, parent: { $0 > 10 ? $0 - 10 : 1 }
      ).read(try ends(), from: 40)
    }
  }

  /// Whether a gate that finds these sockets waits on, however long, while the timers of all of them stand still.
  private static func endsNothing(_ sockets: [pid_t: [Socket]]) throws -> Bool {
    let ends = try ends()
    var moved: Int32 = 0
    let clock = SuspendingClock.now
    var time = clock
    var silence = DeviceConnectionSilence(
      timer: {
        DeviceConnectionTimer(
          sockets: { sockets[$0]?.map { Socket(handle: $0.handle, ends: $0.ends, timer: $0.timer + moved) } },
          parent: { $0 > 10 ? $0 - 10 : 1 }
        ).read(ends, from: 40)
      })
    silence.now = { time }
    let pipe = Pipe()
    for look in 0..<100 {
      if look < 10 { moved += 1 }
      time = time.advanced(by: silence.limits.look)
      var polled = [pollfd(fd: pipe.fileHandleForReading.fileDescriptor, events: Int16(POLLIN), revents: 0)]
      guard silence.poll(&polled, device: 0, upTo: 1) != nil else { return false }
    }
    return true
  }

  @Test func theConnectionIsFoundPastAShellThatStays() throws {
    let other = Socket(handle: 1, ends: try Self.ends("100.64.0.9 50001 100.64.0.1 22"), timer: 5)
    let own = Socket(handle: 1, ends: try Self.ends(), timer: 7)
    #expect(try Self.read([40: [], 30: [other], 20: [other, own]]) == 7)
    #expect(try Self.read([40: [own]]) == 7)
    #expect(try !Self.endsNothing([40: [], 30: [other], 20: [other, own]]))
  }

  @Test func theSearchEndsBeforeAProcessThatCantBeRead() throws {
    let own = Socket(handle: 1, ends: try Self.ends(), timer: 7)
    var asked: [pid_t] = []
    #expect(try Self.read([40: [], 30: [], 10: [own]]) { asked.append($0) } == nil)
    #expect(asked == [40, 30, 20])
    #expect(try Self.endsNothing([40: [], 30: [], 10: [own]]))
    #expect(DeviceConnectionTimer().sockets(1) == nil)
  }

  @Test func withoutAMatchingSocketNothingEnds() throws {
    for other in [
      "100.64.0.8 50000 100.64.0.1 22", "100.64.0.9 50001 100.64.0.1 22", "100.64.0.9 50000 100.64.0.2 22",
      "100.64.0.9 50000 100.64.0.1 23", "100.64.0.1 22 100.64.0.9 50000",
    ] {
      let sockets = [Socket(handle: 1, ends: try Self.ends(other), timer: 7)]
      #expect(try Self.read([40: [], 30: [], 20: sockets, 10: []]) == nil, "\(other)")
      #expect(try Self.endsNothing([40: [], 30: [], 20: sockets, 10: []]), "\(other)")
    }
  }

  @Test func severalDescriptorsOfOneSocketAreOneConnection() throws {
    let own = Socket(handle: 1, ends: try Self.ends(), timer: 7)
    #expect(try Self.read([40: [], 30: [], 20: [own, own], 10: []]) == 7)
    #expect(try !Self.endsNothing([40: [], 30: [], 20: [own, own], 10: []]))
  }

  @Test(arguments: [[1, 2], [1, 1, 2], [0, 0], [0, 1]] as [[UInt64]])
  func withTwoMatchingSocketsOrTwoThatCantBeToldApartNothingEnds(_ handles: [UInt64]) throws {
    let found = try handles.map { Socket(handle: $0, ends: try Self.ends(), timer: 7) }
    let sockets: [pid_t: [Socket]] = [40: [], 30: [], 20: found, 10: [found[0]]]
    #expect(try Self.read(sockets) == nil)
    #expect(try Self.endsNothing(sockets))
  }

  @Test func addressesAreComparedNotTheirText() throws {
    #expect(try Self.ends("::ffff:100.64.0.9 50000 ::ffff:100.64.0.1 22") == Self.ends())
    #expect(try Self.ends("fe80:0:0::1%en0 50000 fe80::2%en0 22") == Self.ends("fe80::1 50000 fe80::2 22"))
    #expect(try Self.ends("::1 50000 ::1 22") != Self.ends("127.0.0.1 50000 127.0.0.1 22"))
    for text in [
      nil, "", "100.64.0.9", "100.64.0.9 50000 100.64.0.1", "a 50000 b 22", "100.64.0.9 70000 100.64.0.1 22",
    ] {
      #expect(Ends(sshConnection: text) == nil, "\(text ?? "nil")")
    }
  }

  @Test(arguments: ["127.0.0.1", "::1"])
  func aRealSocketsEndsMatchWhatSSHSaysOfThem(_ address: String) throws {
    let pair = try LoopbackConnection(address)
    defer { pair.end() }
    let ends = try Self.ends("\(address) \(pair.clientPort) \(address) \(pair.serverPort)")
    #expect(DeviceConnectionTimer().read(ends, from: getpid()) != nil)
    let open = try #require(DeviceConnectionTimer().sockets(getpid()))
    #expect(open.count { $0.ends == ends } == 1)
  }

  @Test(arguments: ["127.0.0.1", "::1"])
  func aRealSocketWithTwoDescriptorsIsOneAndItsOtherEndAnother(_ address: String) throws {
    let pair = try LoopbackConnection(address)
    defer { pair.end() }
    let ends = try Self.ends("\(address) \(pair.clientPort) \(address) \(pair.serverPort)")
    let others = try Self.ends("\(address) \(pair.serverPort) \(address) \(pair.clientPort)")
    let copy = dup(pair.server)
    defer { close(copy) }
    let open = try #require(DeviceConnectionTimer().sockets(getpid()))
    let handles = open.filter { $0.ends == ends }.map(\.handle)
    #expect(handles.count == 2 && Set(handles).count == 1 && !handles.contains(0))
    #expect(Set(open.filter { $0.ends == others }.map(\.handle)).isDisjoint(with: handles))
    #expect(DeviceConnectionTimer().read(ends, from: getpid()) != nil)
  }
}

/// A TCP connection of this process with itself.
nonisolated private struct LoopbackConnection {
  let clientPort: UInt16
  let serverPort: UInt16
  private let descriptors: [Int32]
  var server: Int32 { descriptors[2] }

  init(_ address: String) throws {
    var hints = addrinfo()
    hints.ai_socktype = SOCK_STREAM
    hints.ai_flags = AI_NUMERICHOST
    var found: UnsafeMutablePointer<addrinfo>?
    try #require(getaddrinfo(address, "0", &hints, &found) == 0)
    defer { freeaddrinfo(found) }
    let place = try #require(found?.pointee)
    let listener = socket(place.ai_family, SOCK_STREAM, 0)
    try #require(bind(listener, place.ai_addr, place.ai_addrlen) == 0 && listen(listener, 1) == 0)
    var name = sockaddr_storage()
    var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
    let client = socket(place.ai_family, SOCK_STREAM, 0)
    let isConnected = withUnsafeMutablePointer(to: &name) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        getsockname(listener, $0, &length) == 0 && connect(client, $0, length) == 0
      }
    }
    try #require(isConnected)
    descriptors = [listener, client, accept(listener, nil, nil)]
    serverPort = Self.port(name)
    var own = sockaddr_storage()
    length = socklen_t(MemoryLayout<sockaddr_storage>.size)
    _ = withUnsafeMutablePointer(to: &own) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(client, $0, &length) }
    }
    clientPort = Self.port(own)
  }

  func end() { for descriptor in descriptors { close(descriptor) } }

  private static func port(_ name: sockaddr_storage) -> UInt16 {
    withUnsafeBytes(of: name) { UInt16(bigEndian: $0.loadUnaligned(fromByteOffset: 2, as: UInt16.self)) }
  }
}
