import Foundation
import Synchronization

@testable import KageMobileKit

/// What reached a Mac over the typing connection. While requests are held, each waits as it does while its channel
/// opens: the app can stop waiting for its answer, and it still reaches the Mac once it is let go, unless its permit
/// was withdrawn.
final class RequestsOnTheirWay: Sendable {
  enum Sent: Equatable {
    case request(DeviceGateRequest)
    case message(DeviceSayMessage)
    case answer(ClaudeRequestAnswer)
    case photo(Data)
  }

  private struct Held {
    var id: UUID
    var sent: Sent
    var permit: SendPermit
    var waiter: CheckedContinuation<Void, any Error>?
  }

  private struct State {
    var isHolding = false
    var held: [Held] = []
    var heard: [Sent] = []
  }

  private let state = Mutex(State())

  /// What stands before its channel, given up or not.
  var held: [Sent] { state.withLock { $0.held.map(\.sent) } }
  var heard: [Sent] { state.withLock { $0.heard } }

  func hold() { state.withLock { $0.isHolding = true } }

  func letGo() {
    let held = state.withLock { state in
      defer { (state.isHolding, state.held) = (false, []) }
      return state.held.map { request in
        (request.waiter, Result { try request.permit.handOver { state.heard.append(request.sent) } })
      }
    }
    for (waiter, outcome) in held { waiter?.resume(with: outcome) }
  }

  func watching(_ link: MacLink) -> MacLink {
    var watched = link
    watched.run = { request, permit in
      try await self.pass(.request(request), permit)
      return try await link.run(request, permit)
    }
    watched.say = { session, message, permit in
      try await self.pass(.message(message), permit)
      return try await link.say(session, message, permit)
    }
    watched.answer = { session, answer, permit in
      try await self.pass(.answer(answer), permit)
      return try await link.answer(session, answer, permit)
    }
    watched.upload = { format, image, permit in
      try await self.pass(.photo(image), permit)
      return try await link.upload(format, image, permit)
    }
    return watched
  }

  private func pass(_ sent: Sent, _ permit: SendPermit) async throws {
    let id = UUID()
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { waiter in
        let isGivenUp = Task.isCancelled
        let outcome = state.withLock { state -> Result<Void, any Error>? in
          guard state.isHolding else { return Result { try permit.handOver { state.heard.append(sent) } } }
          state.held.append(Held(id: id, sent: sent, permit: permit, waiter: isGivenUp ? nil : waiter))
          return nil
        }
        if isGivenUp {
          waiter.resume(throwing: CancellationError())
        } else if let outcome {
          waiter.resume(with: outcome)
        }
      }
    } onCancel: {
      let waiter = state.withLock { state -> CheckedContinuation<Void, any Error>? in
        guard let index = state.held.firstIndex(where: { $0.id == id }) else { return nil }
        defer { state.held[index].waiter = nil }
        return state.held[index].waiter
      }
      waiter?.resume(throwing: CancellationError())
    }
  }
}
