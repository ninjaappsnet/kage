import CryptoKit
import Darwin
import Foundation
import Synchronization
import Testing

final class LoopbackHost: Sendable {
  static let address = "::1"

  let port: Int
  let conversations: AsyncStream<Data>
  let arrivals: AsyncStream<Void>

  private let listener: any DispatchSourceRead
  private let stopped: AsyncStream<Void>
  private let clients = Mutex<[Int32: any DispatchSourceRead]>([:])

  init(port: Int = 0, greeting: Data = Data()) throws {
    let descriptor = socket(AF_INET6, SOCK_STREAM, 0)
    guard descriptor >= 0 else { throw POSIXError(.ENOTSOCK) }
    var reuse: Int32 = 1
    setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in6()
    address.sin6_family = sa_family_t(AF_INET6)
    address.sin6_port = in_port_t(port).bigEndian
    address.sin6_addr = in6addr_loopback
    var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
    let isListening = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
        bind(descriptor, raw, length) == 0 && listen(descriptor, 8) == 0 && getsockname(descriptor, raw, &length) == 0
      }
    }
    guard isListening else {
      close(descriptor)
      throw POSIXError(.EADDRINUSE)
    }
    self.port = Int(in_port_t(bigEndian: address.sin6_port))
    let (conversations, continuation) = AsyncStream.makeStream(of: Data.self)
    self.conversations = conversations
    let (arrivals, arrived) = AsyncStream.makeStream(of: Void.self)
    self.arrivals = arrivals
    let (stopped, stop) = AsyncStream.makeStream(of: Void.self)
    self.stopped = stopped
    let queue = DispatchQueue(label: "net.ninjaapps.kage.tests.loopback-host")
    listener = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
    listener.setCancelHandler {
      close(descriptor)
      stop.finish()
    }
    listener.setEventHandler { [weak self] in
      let client = accept(descriptor, nil, nil)
      guard client >= 0 else { return }
      let isStillConnected = fcntl(client, F_SETNOSIGPIPE, 1) == 0
      if isStillConnected { _ = greeting.withUnsafeBytes { write(client, $0.baseAddress, $0.count) } }
      self?.serve(client, on: queue, ended: continuation)
      arrived.yield()
    }
    listener.activate()
  }

  deinit {
    listener.cancel()
    clients.withLock { clients in for client in clients.values { client.cancel() } }
  }

  func stop() async {
    listener.cancel()
    _ = await stopped.first { _ in true }
  }

  func nextArrival() async { _ = await arrivals.first { _ in true } }

  func nextConversation() async -> Data? { await conversations.first { _ in true } }

  private func serve(_ client: Int32, on queue: DispatchQueue, ended: AsyncStream<Data>.Continuation) {
    let source = DispatchSource.makeReadSource(fileDescriptor: client, queue: queue)
    let received = Mutex(Data())
    source.setCancelHandler { close(client) }
    source.setEventHandler { [weak self] in
      var bytes = [UInt8](repeating: 0, count: 65_536)
      let count = read(client, &bytes, bytes.count)
      guard count <= 0 else { return received.withLock { $0.append(contentsOf: bytes.prefix(count)) } }
      ended.yield(received.withLock { $0 })
      source.cancel()
      self?.clients.withLock { $0[client] = nil }
    }
    clients.withLock { $0[client] = source }
    source.activate()
  }
}

enum SSHGreeting {
  private static let version = Data("SSH-2.0-Contract\r\n".utf8)
  private static let keyExchangeInit: UInt8 = 20
  private static let keyExchangeReply: UInt8 = 31

  static func offering(hostKeyTypes: String) -> Data {
    let lists = [
      "curve25519-sha256", hostKeyTypes, "aes256-gcm@openssh.com", "aes256-gcm@openssh.com", "hmac-sha2-256",
      "hmac-sha2-256", "none", "none", "", "",
    ]
    let cookie = Data(repeating: 7, count: 16)
    let noGuessAndReserved = Data(repeating: 0, count: 5)
    return version
      + packet(
        lists.reduce(into: Data([keyExchangeInit]) + cookie) { $0 += string(Data($1.utf8)) } + noGuessAndReserved)
  }

  static func showing(hostKey blob: Data, offering type: String) -> Data {
    let unproven = string(Data(type.utf8)) + string(Data(repeating: 9, count: 64))
    let exchangeKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
    return offering(hostKeyTypes: type)
      + packet(Data([keyExchangeReply]) + string(blob) + string(exchangeKey) + string(unproven))
  }

  static func rsaHostKey() -> Data {
    string(Data("ssh-rsa".utf8)) + string(Data([1, 0, 1])) + string(Data(repeating: 0x55, count: 256))
  }

  static func isOnlyVersionAndAlgorithms(_ sent: Data) -> Bool {
    messages(sent)?.allSatisfy { $0 == keyExchangeInit } == true
  }

  static func isOnlyVersionAndKeyExchange(_ sent: Data) -> Bool {
    let keyExchangeRequest: UInt8 = 30
    return messages(sent).map { Set($0).isSubset(of: [keyExchangeInit, keyExchangeRequest]) } == true
  }

  private static func messages(_ sent: Data) -> [UInt8]? {
    guard sent.starts(with: Data("SSH-2.0-".utf8)), let newline = sent.firstIndex(of: UInt8(ascii: "\n")) else {
      return nil
    }
    var rest = sent[sent.index(after: newline)...]
    var messages: [UInt8] = []
    while !rest.isEmpty {
      let length = 4 + rest.prefix(4).reduce(0) { $0 << 8 | Int($1) }
      guard length > 5, rest.count >= length, let message = rest.dropFirst(5).first else { return nil }
      messages.append(message)
      rest = rest.dropFirst(length)
    }
    return messages
  }

  private static func packet(_ payload: Data) -> Data {
    let padding = 4 + (8 - (payload.count + 9) % 8) % 8
    return length(payload.count + padding + 1) + Data([UInt8(padding)]) + payload + Data(repeating: 0, count: padding)
  }

  private static func string(_ bytes: Data) -> Data { length(bytes.count) + bytes }

  private static func length(_ count: Int) -> Data { withUnsafeBytes(of: UInt32(count).bigEndian) { Data($0) } }
}
