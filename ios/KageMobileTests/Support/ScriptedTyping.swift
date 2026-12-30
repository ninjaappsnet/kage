import Foundation
import NIOSSH
import Synchronization

@testable import KageMobileKit

/// The typing connections a phone makes, answered by the test, and everything that was sent over them.
final class ScriptedTyping: Sendable {
  enum Stage: Hashable {
    case opening
    case open
  }

  struct Connection: Equatable {
    var number: Int
    var endpoint: MacEndpoint
    var stage = Stage.opening
    var isToldToClose = false
  }

  struct Attach: Equatable {
    var number: Int
    var session: String
    var mac: MacEndpoint
    var stage = Stage.opening
  }

  struct Written: Equatable {
    var session: String
    var mac: MacEndpoint
    var text: String
  }

  struct Said: Equatable {
    var session: String
    var message: DeviceSayMessage
  }

  struct Answered: Equatable {
    var session: String
    var answer: ClaudeRequestAnswer
  }

  struct Upload: Equatable {
    var number: Int
    var format: DeviceImageFormat
  }

  private struct HeldUpload {
    var call: UUID
    var upload: Upload
    var answer: CheckedContinuation<String, any Error>
  }

  private struct Script {
    var connection: Connection?
    var connections = 0
    var endpoints: [MacEndpoint] = []
    var opening: CheckedContinuation<MacLink, any Error>?
    var closing: [CheckedContinuation<Void, Never>] = []
    var attach: Attach?
    var attaches = 0
    var attachOpening: (call: UUID, answer: CheckedContinuation<MacAttachment, any Error>)?
    var attachEnd: CheckedContinuation<MacAttachment.End, Never>?
    var written: [Written] = []
    var uploads: [HeldUpload] = []
    var requests: [DeviceGateRequest] = []
    var said: [Said] = []
    var answered: [Answered] = []
    var runs: [(call: UUID, answer: CheckedContinuation<KageSSHOutput, any Error>)] = []
    var uploadsBegun = 0
    var problems: [String] = []
    var calls = 0

    var isInUse: Bool { connection?.stage == .open && connection?.isToldToClose == false }
  }

  private let script = Mutex(Script())
  private let key: NIOSSHPublicKey

  init(_ keys: DeviceKeys) { key = keys.typing.signingKey.publicKey }

  var connection: Connection? { script.withLock { $0.connection } }
  var isInUse: Bool { script.withLock { $0.connection?.isToldToClose == false } }
  var endpoints: [MacEndpoint] { script.withLock { $0.endpoints } }
  var attach: Attach? { script.withLock { $0.attach } }
  var attaches: Int { script.withLock { $0.attaches } }
  var written: [Written] { script.withLock { $0.written } }
  var texts: [String] { written.map(\.text) }
  var uploads: [Upload] { script.withLock { $0.uploads.map(\.upload) } }
  var requests: [DeviceGateRequest] { script.withLock { $0.requests } }
  var said: [Said] { script.withLock { $0.said } }
  var answered: [Answered] { script.withLock { $0.answered } }
  var runsInFlight: Int { script.withLock { $0.runs.count } }
  var problems: [String] { script.withLock { $0.problems } }
  var calls: Int { script.withLock { $0.calls } }

  func accept() {
    let (opening, number) = script.withLock { script in
      defer { script.opening = nil }
      script.connection?.stage = .open
      return (script.opening, script.connection?.number ?? 0)
    }
    opening?.resume(returning: link(number))
  }

  func refuse(_ error: any Error) {
    let opening = script.withLock { script in
      defer { script.opening = nil }
      script.connection = nil
      return script.opening
    }
    opening?.resume(throwing: error)
  }

  /// The connection is gone, whoever closed it.
  func end() {
    guard connection?.stage == .open else { return refuse(CancellationError()) }
    let over = script.withLock { script in
      defer {
        script.connection = nil
        script.closing = []
        script.uploads = []
        script.runs = []
        (script.attach, script.attachOpening, script.attachEnd) = (nil, nil, nil)
      }
      return script
    }
    for waiter in over.closing { waiter.resume() }
    for upload in over.uploads { upload.answer.resume(throwing: KageSSHError.closed) }
    for run in over.runs { run.answer.resume(throwing: KageSSHError.closed) }
    over.attachOpening?.answer.resume(throwing: KageSSHError.closed)
    over.attachEnd?.resume(returning: .failed)
  }

  func openAttach() {
    let (opening, number) = script.withLock { script in
      defer { script.attachOpening = nil }
      script.attach?.stage = .open
      return (script.attachOpening?.answer, script.attach?.number ?? 0)
    }
    opening?.resume(returning: attachment(number))
  }

  func refuseAttach(_ error: any Error) {
    let opening = script.withLock { script in
      defer { (script.attachOpening, script.attach) = (nil, nil) }
      return script.attachOpening?.answer
    }
    opening?.resume(throwing: error)
  }

  func endAttach(_ end: MacAttachment.End) { leaveAttach(attach?.number ?? 0, end) }

  func answerUpload(_ answer: Result<String, any Error>) {
    script.withLock { $0.uploads.isEmpty ? nil : $0.uploads.removeFirst() }?.answer.resume(with: answer)
  }

  func answerRun(_ answer: Result<KageSSHOutput, any Error>, at index: Int = 0) {
    script.withLock { $0.runs.indices.contains(index) ? $0.runs.remove(at: index) : nil }?.answer.resume(with: answer)
  }

  func open(_ endpoint: MacEndpoint, _ key: NIOSSHPrivateKey) async throws -> MacLink {
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { opening in
        script.withLock { script in
          script.calls += 1
          script.connections += 1
          if Task.isCancelled { script.problems.append("opens a connection after locking") }
          if script.connection != nil { script.problems.append("opens a connection while another one exists") }
          if key.publicKey != self.key { script.problems.append("types with another key") }
          script.connection = Connection(
            number: script.connections, endpoint: endpoint, isToldToClose: Task.isCancelled)
          script.endpoints.append(endpoint)
          script.opening = opening
        }
      }
    } onCancel: {
      script.withLock { $0.connection?.isToldToClose = true }
    }
  }

  private func link(_ number: Int) -> MacLink {
    MacLink(
      run: { request, permit in
        try permit.check()
        return try await self.run(request)
      },
      watch: { _ in
        self.script.withLock { $0.problems.append("watches over the typing connection") }
        return AsyncThrowingStream { $0.finish() }
      },
      chat: { _, _, _ in
        self.script.withLock { $0.problems.append("opens a chat over the typing connection") }
        return .none
      },
      close: {
        self.script.withLock { script in
          script.calls += 1
          if script.connection?.number == number { script.connection?.isToldToClose = true }
        }
        await self.untilEnded(number)
      },
      closed: { await self.untilEnded(number) },
      files: {
        self.script.withLock { $0.problems.append("reads files over the typing connection") }
        return ScriptedFiles.none
      },
      named: { _, _ in
        self.script.withLock { $0.problems.append("reads named files over the typing connection") }
        return ScriptedFiles.none
      },
      type: { try await self.attach($0) },
      say: { session, message, permit in
        try permit.check()
        return try await self.run(.say(session: session)) { $0.said.append(Said(session: session, message: message)) }
      },
      upload: { format, _, permit in
        try permit.check()
        return try await self.upload(format)
      },
      traffic: { 0 },
      requests: { _, _, _, _, _, _ in
        self.script.withLock { $0.problems.append("lists Claude's requests over the typing connection") }
        return AsyncThrowingStream { $0.finish() }
      },
      answer: { session, answer, permit in
        try permit.check()
        return try await self.run(.answer(session: session)) {
          $0.answered.append(Answered(session: session, answer: answer))
        }
      })
  }

  private func untilEnded(_ number: Int) async {
    await withCheckedContinuation { waiter in
      let isOver = script.withLock { script in
        guard script.connection?.number == number else { return true }
        script.closing.append(waiter)
        return false
      }
      if isOver { waiter.resume() }
    }
  }

  private func attach(_ session: String) async throws -> MacAttachment {
    let call = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { opening in
        let isOver = script.withLock { script in
          script.calls += 1
          script.attaches += 1
          if !script.isInUse { script.problems.append("attaches without a connection") }
          if script.attach != nil { script.problems.append("attaches to two sessions at once") }
          guard !Task.isCancelled else { return true }
          script.attach = script.connection.map {
            Attach(number: script.attaches, session: session, mac: $0.endpoint)
          }
          script.attachOpening = (call, opening)
          return false
        }
        if isOver { opening.resume(throwing: CancellationError()) }
      }
    } onCancel: {
      let opening = script.withLock { script -> CheckedContinuation<MacAttachment, any Error>? in
        guard script.attachOpening?.call == call else { return nil }
        defer { (script.attach, script.attachOpening) = (nil, nil) }
        return script.attachOpening?.answer
      }
      opening?.resume(throwing: CancellationError())
    }
  }

  private func attachment(_ number: Int) -> MacAttachment {
    MacAttachment(
      write: { self.write($0, on: number) },
      close: { self.leaveAttach(number, .ended) },
      end: {
        await withCheckedContinuation { end in
          let isOver = self.script.withLock { script in
            guard script.attach?.number == number else { return true }
            script.attachEnd = end
            return false
          }
          if isOver { end.resume(returning: .ended) }
        }
      })
  }

  private func leaveAttach(_ number: Int, _ end: MacAttachment.End) {
    let waiter = script.withLock { script -> CheckedContinuation<MacAttachment.End, Never>? in
      script.calls += 1
      guard script.attach?.number == number else { return nil }
      defer { (script.attach, script.attachEnd) = (nil, nil) }
      return script.attachEnd
    }
    waiter?.resume(returning: end)
  }

  private func write(_ bytes: Data, on number: Int) -> Bool {
    script.withLock { script in
      script.calls += 1
      guard let attach = script.attach, attach.number == number, attach.stage == .open, script.isInUse else {
        script.problems.append("writes to a session that isn't attached")
        return false
      }
      script.written.append(
        Written(session: attach.session, mac: attach.mac, text: String(bytes: bytes, encoding: .utf8) ?? "?"))
      return true
    }
  }

  private func upload(_ format: DeviceImageFormat) async throws -> String {
    let call = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { answer in
        let isOver = script.withLock { script in
          script.calls += 1
          script.uploadsBegun += 1
          guard !Task.isCancelled else { return true }
          let upload = Upload(number: script.uploadsBegun, format: format)
          script.uploads.append(HeldUpload(call: call, upload: upload, answer: answer))
          return false
        }
        if isOver { answer.resume(throwing: CancellationError()) }
      }
    } onCancel: {
      let answer = script.withLock { script -> CheckedContinuation<String, any Error>? in
        guard let index = script.uploads.firstIndex(where: { $0.call == call }) else { return nil }
        return script.uploads.remove(at: index).answer
      }
      answer?.resume(throwing: CancellationError())
    }
  }

  private func run(
    _ request: DeviceGateRequest, noting note: @Sendable (inout Script) -> Void = { _ in }
  ) async throws -> KageSSHOutput {
    let call = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { answer in
        let isOver = script.withLock { script in
          script.calls += 1
          if !script.isInUse { script.problems.append("runs \(request) without a connection") }
          script.requests.append(request)
          note(&script)
          guard !Task.isCancelled else { return true }
          script.runs.append((call, answer))
          return false
        }
        if isOver { answer.resume(throwing: CancellationError()) }
      }
    } onCancel: {
      let answer = script.withLock { script -> CheckedContinuation<KageSSHOutput, any Error>? in
        guard let index = script.runs.firstIndex(where: { $0.call == call }) else { return nil }
        return script.runs.remove(at: index).answer
      }
      answer?.resume(throwing: CancellationError())
    }
  }
}
