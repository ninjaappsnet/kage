import ComposableArchitecture
import Foundation
import NIOSSH

/// One open SSH connection to a paired Mac, carrying any number of requests at once.
struct MacLink: Sendable {
  var run: @Sendable (DeviceGateRequest) async throws -> KageSSHOutput
  var watch: @Sendable (_ session: String) -> AsyncThrowingStream<SessionFrame, any Error>
  var chat: @Sendable (_ session: String, _ lastRow: DeviceChatLastRow?) -> MacChat
  var close: @Sendable () async -> Void
  var closed: @Sendable () async -> Void
  var files: @Sendable () -> MacFiles
  /// What a message of the session's Claude names, and what is below it when it is a folder.
  var named: @Sendable (_ session: String, _ file: DeviceNamedFile) -> MacFiles
  /// Returns once the Mac runs the attach; throws KageSSHError, or SessionWatchProblem.refused with the gate's text.
  var attach: @Sendable (_ session: String, _ size: TerminalSize) async throws -> MacAttachment
  /// Sends an image with `kage1 image` and returns its path on the Mac.
  var upload: @Sendable (_ format: DeviceImageFormat, _ image: Data) async throws -> String
  /// How many times anything moved on a channel the app opened, never counting a reply to ``LinkHeartbeat``.
  var traffic: @Sendable () -> Int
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
