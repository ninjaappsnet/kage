import CryptoKit
import Foundation
import NIOSSH
import Synchronization

@testable import KageMobileKit

/// A made-up Mac that is asked over connections of their own while it pairs. It holds logins or channels as long as the
/// test wants, and somebody types a code at it. A command whose channel it holds still arrives after the app gave it
/// up, as it does over SSH, unless its permit was withdrawn.
final class PairingMac: Sendable {
  enum Stage: Hashable {
    case login
    case channel
  }

  struct Asked: Equatable {
    var connections = 0
    var logins = 0
    var commands = 0
  }

  private struct Window {
    var pairing: UUID
    var isClosed = false
    var requests: [DevicePairingRequest] = []
  }

  private struct Held {
    var id: UUID
    var stage: Stage
    var arrives: @Sendable () throws -> Void
    var waiter: CheckedContinuation<Void, any Error>?
  }

  private struct State {
    var asked = Asked()
    var windows: [String: Window] = [:]
    var devices: [DeviceKey] = []
    var holding: Set<Stage> = []
    var held: [Held] = []
  }

  let name: String
  private let endpoint: MacEndpoint
  private let state = Mutex(State())

  init(_ name: String) {
    self.name = name
    endpoint = PairedMac.studio(name).endpoint
  }

  var asked: Asked { state.withLock { $0.asked } }
  var isHolding: Bool { state.withLock { !$0.held.isEmpty } }
  var requests: [DevicePairingRequest] { state.withLock { $0.windows.values.flatMap(\.requests) } }

  var client: MacConnectionClient {
    MacConnectionClient(
      run: { command, _, key, permit in try await self.run(command, key.publicKey, permit) },
      authenticate: { _, key, permit in try await self.logIn(key.publicKey, permit) })
  }

  /// Add Device was chosen. The invite is what the phone scans.
  func opensAWindow(until end: Date) -> DevicePairingInvite {
    let key = P256.Signing.PrivateKey()
    let invite = DevicePairingInvite(
      id: UUID(), key: key.rawRepresentation, macName: name, user: endpoint.user, port: endpoint.port,
      addresses: endpoint.addresses, hostKeys: endpoint.hostKeys, expiresAt: end)
    state.withLock { $0.windows[Self.line(NIOSSHPrivateKey(p256Key: key).publicKey)] = Window(pairing: invite.id) }
    return invite
  }

  /// Adds the device whose request has these digits, as typing them at the Mac does.
  func somebodyTypes(_ code: String) -> Bool {
    state.withLock { state in
      for (line, window) in state.windows {
        let request = window.requests.last {
          DevicePairingCode.code(pairingID: window.pairing, view: $0.view, typing: $0.typing) == code
        }
        guard let request else { continue }
        state.windows[line]?.isClosed = true
        state.devices.append(request.view)
        return true
      }
      return false
    }
  }

  func hold(_ stage: Stage) { state.withLock { _ = $0.holding.insert(stage) } }

  func letGo() {
    let held = state.withLock { state in
      defer { (state.holding, state.held) = ([], []) }
      return state.held
    }
    for held in held {
      let arrival = Result { try held.arrives() }
      held.waiter?.resume(with: arrival)
    }
  }

  private func run(_ command: String, _ key: NIOSSHPublicKey, _ permit: SendPermit) async throws -> KageSSHOutput {
    try await logIn(key, permit)
    try await wait(at: .channel) { try permit.handOver { self.hears(command, from: key) } }
    guard command == DeviceGateRequest.snapshot.command else { return KageSSHOutput(exitStatus: 0, output: Data()) }
    return MacSnapshot.studio(name: name).answer
  }

  private func logIn(_ key: NIOSSHPublicKey, _ permit: SendPermit) async throws {
    try permit.check()
    state.withLock { state in
      state.asked.connections += 1
      state.asked.logins += 1
    }
    try await wait(at: .login) {}
    guard accepts(key) else { throw KageSSHError.notAccepted }
  }

  private func accepts(_ key: NIOSSHPublicKey) -> Bool {
    let line = Self.line(key)
    return state.withLock { state in
      if let window = state.windows[line] { return !window.isClosed }
      return state.devices.contains { line == $0.text }
    }
  }

  private func hears(_ command: String, from key: NIOSSHPublicKey) {
    state.withLock { state in
      state.asked.commands += 1
      guard let request = try? DevicePairingRequest.parse(command).get() else { return }
      state.windows[Self.line(key)]?.requests.append(request)
    }
  }

  private func wait(at stage: Stage, _ arrives: @escaping @Sendable () throws -> Void) async throws {
    try Task.checkCancellation()
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { waiter in
        let isHeld = state.withLock { state in
          guard state.holding.contains(stage) else { return false }
          state.held.append(Held(id: id, stage: stage, arrives: arrives, waiter: waiter))
          return true
        }
        if !isHeld { waiter.resume(with: Result { try arrives() }) }
      }
    } onCancel: {
      giveUp(id)
    }
  }

  private func giveUp(_ id: UUID) {
    let waiter = state.withLock { state -> CheckedContinuation<Void, any Error>? in
      guard let index = state.held.firstIndex(where: { $0.id == id }) else { return nil }
      guard state.held[index].stage == .channel else { return state.held.remove(at: index).waiter }
      defer { state.held[index].waiter = nil }
      return state.held[index].waiter
    }
    waiter?.resume(throwing: CancellationError())
  }

  private static func line(_ key: NIOSSHPublicKey) -> String { String(openSSHPublicKey: key) }
}
