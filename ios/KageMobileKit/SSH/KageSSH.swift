import Foundation
import NIOCore
import NIOPosix
import NIOSSH

public struct MacEndpoint: Codable, Equatable, Sendable {
  public var addresses: [String]
  public var port: Int
  public var user: String
  public var hostKeys: [String]

  public init(addresses: [String], port: Int, user: String, hostKeys: [String]) {
    self.addresses = addresses
    self.port = port
    self.user = user
    self.hostKeys = hostKeys
  }
}

public struct KageSSHOutput: Equatable, Sendable {
  public var exitStatus: Int
  public var output: Data
  public var errors: Data

  public init(exitStatus: Int, output: Data, errors: Data = Data()) {
    self.exitStatus = exitStatus
    self.output = output
    self.errors = errors
  }
}

public enum KageSSHError: LocalizedError, Equatable, Sendable {
  case hostIdentityChanged
  case notAccepted
  case unreachable
  case timedOut
  case noAnswer
  case closed
  case keyUnusable

  public var errorDescription: String? {
    switch self {
    case .hostIdentityChanged:
      "The Mac's identity changed, so Kage didn't connect. If you replaced or reset that Mac, pair with it again."
    case .notAccepted: "The Mac didn't accept this iPhone's key."
    case .unreachable: "Kage couldn't reach the Mac."
    case .timedOut: "The Mac didn't answer in time."
    case .noAnswer: "The Mac didn't finish answering in time."
    case .closed: "The Mac closed the connection."
    case .keyUnusable:
      "This device couldn't use its key, so Kage stopped connecting. Tap Try Again to be asked again. If Face ID or "
        + "Touch ID was set up again since pairing, forget every Mac on this device and pair again."
    }
  }

  static func meansAnotherHostKey(_ error: any Error) -> Bool {
    if let error = error as? KageSSHError { return error == .hostIdentityChanged }
    guard let type = (error as? NIOSSHError)?.type else { return false }
    return [
      .keyExchangeNegotiationFailure, .invalidExchangeHashSignature, .invalidHostKeyForKeyExchange, .unknownPublicKey,
    ].contains(type)
  }
}

public enum KageSSH {
  struct Limits: Equatable, Sendable {
    var find: TimeAmount = .seconds(5)
    var login: TimeAmount = .seconds(30)
    var command: TimeAmount = .seconds(30)
  }

  private static let answeringThread = MultiThreadedEventLoopGroup(numberOfThreads: 1)

  static var answeringLoop: any EventLoop { answeringThread.next() }

  /// Neither dials nor hands the command over once the permit was withdrawn.
  public static func run(
    _ command: String, on endpoint: MacEndpoint, key: NIOSSHPrivateKey, permit: SendPermit
  ) async throws -> KageSSHOutput {
    try permit.check()
    let connection = try await connect(to: endpoint, key: key)
    defer { connection.close() }
    return try await connection.run(command, permit: permit)
  }

  /// Doesn't dial once the permit was withdrawn.
  public static func authenticate(on endpoint: MacEndpoint, key: NIOSSHPrivateKey, permit: SendPermit) async throws {
    try permit.check()
    try await connect(to: endpoint, key: key).close()
  }

  /// Opens one logged-in connection to the Mac at whichever of its addresses proves a pinned host key first.
  /// The caller closes it.
  public static func connect(to endpoint: MacEndpoint, key: NIOSSHPrivateKey) async throws -> KageSSHConnection {
    try await connect(to: endpoint, key: key, limits: Limits())
  }

  static func connect(
    to endpoint: MacEndpoint, key: NIOSSHPrivateKey, limits: Limits,
    threads: any EventLoopGroup = MultiThreadedEventLoopGroup.singleton, willSign: @escaping @Sendable () -> Void = {}
  ) async throws -> KageSSHConnection {
    try await HostDialer(endpoint, key: key, limits: limits, threads: threads, willSign: willSign).connect()
  }
}
