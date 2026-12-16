import ComposableArchitecture
import LocalAuthentication

/// One Face ID or Touch ID the user gave. It serves every signature asked for with it until it is dropped.
final class BiometricPass: @unchecked Sendable, Equatable {
  let context: LAContext
  private let isOver = LockIsolated(false)

  init(_ context: LAContext = LAContext()) { self.context = context }

  var isDropped: Bool { isOver.value }

  func drop() {
    isOver.setValue(true)
    context.invalidate()
  }

  static func == (first: BiometricPass, second: BiometricPass) -> Bool { first === second }
}

enum BiometricsProblem: LocalizedError, Equatable {
  case notSetUp
  case unavailable
  case lockedOut
  case notRecognized
  case cancelled

  init(_ error: any Error) {
    switch error {
    case let problem as BiometricsProblem: self = problem
    case LAError.biometryNotEnrolled, LAError.passcodeNotSet: self = .notSetUp
    case LAError.biometryNotAvailable: self = .unavailable
    case LAError.biometryLockout: self = .lockedOut
    case LAError.userCancel, LAError.appCancel, LAError.systemCancel, LAError.userFallback, is CancellationError:
      self = .cancelled
    default: self = .notRecognized
    }
  }

  var errorDescription: String? {
    switch self {
    case .notSetUp:
      "Kage opens only with Face ID or Touch ID, and neither is set up here. Set one up in the Settings app, then try "
        + "again."
    case .unavailable:
      "Kage can't use Face ID or Touch ID here. If you turned it off for Kage, allow it in the Settings app, then try "
        + "again."
    case .lockedOut:
      "Face ID or Touch ID is off after too many tries. Lock this device, unlock it with its passcode, then try again."
    case .notRecognized: "Kage couldn't confirm it's you. Try again."
    case .cancelled: nil
    }
  }
}

@DependencyClient
struct BiometricsClient: Sendable {
  /// Asks for Face ID or Touch ID, never for the passcode. Throws BiometricsProblem.
  var unlock: @Sendable (_ reason: String) async throws -> BiometricPass
}

extension BiometricsClient {
  /// Asks, and drops an answer nobody waits for any more.
  func answer(to reason: String) async -> Result<BiometricPass, any Error> {
    let answer = await Result { try await unlock(reason) }
    if Task.isCancelled { try? answer.get().drop() }
    return answer
  }
}

extension BiometricsClient: DependencyKey {
  static let liveValue = live()

  static func live(_ context: @escaping @Sendable () -> LAContext = { LAContext() }) -> Self {
    BiometricsClient(unlock: { reason in
      let pass = BiometricPass(context())
      pass.context.localizedFallbackTitle = ""
      do {
        try await withTaskCancellationHandler {
          try await pass.evaluate(reason)
        } onCancel: {
          pass.drop()
        }
      } catch {
        throw BiometricsProblem(error)
      }
      return pass
    })
  }
}

extension BiometricPass {
  fileprivate func evaluate(_ reason: String) async throws {
    try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Void, any Error>) in
      context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { isGiven, error in
        answer.resume(with: isGiven ? .success(()) : .failure(error ?? BiometricsProblem.notRecognized))
      }
    }
  }
}

extension DependencyValues {
  var biometrics: BiometricsClient {
    get { self[BiometricsClient.self] }
    set { self[BiometricsClient.self] = newValue }
  }
}
