import ComposableArchitecture
import NIOSSH

/// One open SSH connection to a paired Mac, carrying any number of requests at once.
struct MacLink: Sendable {
  var run: @Sendable (DeviceGateRequest) async throws -> KageSSHOutput
  var watch: @Sendable (_ session: String) -> AsyncThrowingStream<SessionFrame, any Error>
  var close: @Sendable () async -> Void
  var closed: @Sendable () async -> Void
}

@DependencyClient
struct MacLinkClient: Sendable {
  var open: @Sendable (_ endpoint: MacEndpoint, _ key: NIOSSHPrivateKey) async throws -> MacLink
}

extension MacLinkClient: TestDependencyKey {
  static let testValue = MacLinkClient()
}

extension DependencyValues {
  var macLink: MacLinkClient {
    get { self[MacLinkClient.self] }
    set { self[MacLinkClient.self] = newValue }
  }
}
