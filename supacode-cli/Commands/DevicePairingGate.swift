import Foundation

nonisolated struct DevicePairingGate {
  static let action = DevicePairingRequest.action

  var window: UUID
  var paths: DevicePaths
  var environment: [String: String]

  func run() -> Int32 {
    let request: DevicePairingRequest
    switch DevicePairingRequest.parse(environment["SSH_ORIGINAL_COMMAND"]) {
    case .success(let parsed): request = parsed
    case .failure(let refusal):
      try? log(named: "unknown").refused(refusal.rawValue, action: Self.action)
      return fail(refusal.message, DeviceGate.Exit.refused)
    }
    let log = log(named: request.name)
    do {
      try log.connected()
    } catch {
      return fail("This Mac can't write the device log.", DeviceGate.Exit.refused)
    }
    do {
      try DevicePairing(registry: DeviceRegistry(paths: paths)).receive(request, window: window)
    } catch let problem as DevicePairingProblem {
      try? log.refused(String(describing: problem), action: Self.action)
      return fail(problem.localizedDescription, DeviceGate.Exit.refused)
    } catch {
      try? log.refused(DeviceGateRefusal.failed.rawValue, action: Self.action)
      return fail(error.localizedDescription, DeviceGate.Exit.failed)
    }
    guard (try? log.action(Self.action)) != nil else {
      return fail("This Mac can't write the device log.", DeviceGate.Exit.refused)
    }
    return 0
  }

  private func log(named name: String) -> DeviceGateLog {
    let from = environment["SSH_CONNECTION"]?.split(separator: " ").first.map(String.init)
    return DeviceGateLog(
      url: paths.log, device: name, deviceID: window, access: DeviceGateLog.pairingAccess, from: from)
  }

  private func fail(_ message: String, _ status: Int32) -> Int32 {
    try? FileHandle.standardError.write(contentsOf: Data((message + "\n").utf8))
    return status
  }
}
