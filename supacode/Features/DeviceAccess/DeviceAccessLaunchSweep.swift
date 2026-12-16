import Foundation

nonisolated enum DeviceAccessLaunchSweep {
  static let testHostVariable = "XCTestConfigurationFilePath"

  static func shouldRun(environment: [String: String]) -> Bool {
    environment[testHostVariable] == nil
  }

  @MainActor
  static func run(sweep: @MainActor () -> Void) {
    guard shouldRun(environment: ProcessInfo.processInfo.environment) else { return }
    sweep()
  }
}
