import Foundation
import Synchronization

@testable import KageMobileKit

/// Face ID as the test answers it. Cancelling a prompt takes it away, as iOS does.
final class ScriptedBiometrics: Sendable {
  private struct Prompt {
    var call: UUID
    var answer: CheckedContinuation<BiometricPass, any Error>
  }

  private struct Script {
    var asked = 0
    var reasons: [String] = []
    var prompt: Prompt?
    var passes: [BiometricPass] = []
    var problems: [String] = []

    mutating func isAsked(_ reason: String) {
      asked += 1
      reasons.append(reason)
      if prompt != nil { problems.append("asks while another prompt is on screen") }
    }
  }

  private let isGranting: Bool
  private let script = Mutex(Script())

  init(isGranting: Bool = false) { self.isGranting = isGranting }

  private static let shared = BiometricPass()

  /// Another pass, without another context: iOS gives an app only so many.
  static func pass() -> BiometricPass { BiometricPass(shared.context) }

  static var granting: BiometricsClient { ScriptedBiometrics(isGranting: true).client }

  var asked: Int { script.withLock { $0.asked } }
  var isAsking: Bool { script.withLock { $0.prompt != nil } }
  var reasons: [String] { script.withLock { $0.reasons } }
  var passes: [BiometricPass] { script.withLock { $0.passes } }
  var problems: [String] { script.withLock { $0.problems } }

  var client: BiometricsClient { BiometricsClient(unlock: { try await self.ask($0) }) }

  func succeed() {
    let pass = Self.pass()
    take { $0.passes.append(pass) }?.answer.resume(returning: pass)
  }

  func fail(_ problem: BiometricsProblem = .notRecognized) { take { _ in }?.answer.resume(throwing: problem) }

  private func take(_ change: (inout Script) -> Void) -> Prompt? {
    script.withLock { script in
      guard script.prompt != nil else { return nil }
      change(&script)
      defer { script.prompt = nil }
      return script.prompt
    }
  }

  private func ask(_ reason: String) async throws -> BiometricPass {
    guard !isGranting else {
      let pass = Self.pass()
      script.withLock { script in
        script.isAsked(reason)
        script.passes.append(pass)
      }
      return pass
    }
    let call = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { answer in
        let isOver = script.withLock { script in
          script.isAsked(reason)
          guard !Task.isCancelled else { return true }
          script.prompt = Prompt(call: call, answer: answer)
          return false
        }
        if isOver { answer.resume(throwing: CancellationError()) }
      }
    } onCancel: {
      let prompt = script.withLock { script -> Prompt? in
        guard script.prompt?.call == call else { return nil }
        defer { script.prompt = nil }
        return script.prompt
      }
      prompt?.answer.resume(throwing: CancellationError())
    }
  }
}
