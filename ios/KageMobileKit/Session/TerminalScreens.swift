import ComposableArchitecture
import Foundation

/// Where the connection reducer puts what a watched tab shows: one screen per Mac, applied in call order.
@DependencyClient
struct TerminalScreensClient: Sendable {
  var apply: @Sendable (_ mac: PairedMac.ID, _ frame: SessionFrame) -> Void
  var clear: @Sendable (_ mac: PairedMac.ID) -> Void
}

extension TerminalScreensClient: TestDependencyKey {
  static let testValue = TerminalScreensClient()
}

extension DependencyValues {
  var terminalScreens: TerminalScreensClient {
    get { self[TerminalScreensClient.self] }
    set { self[TerminalScreensClient.self] = newValue }
  }
}
