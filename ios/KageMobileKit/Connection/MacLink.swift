import ComposableArchitecture
import Foundation
import NIOSSH

/// One open SSH connection to a paired Mac, carrying any number of requests at once.
struct MacLink: Sendable {
  /// This and every other request that types or acts is handed over only while its permit stands.
  var run: @Sendable (_ request: DeviceGateRequest, _ permit: SendPermit) async throws -> KageSSHOutput
  var watch: @Sendable (_ session: String) -> AsyncThrowingStream<SessionFrame, any Error>
  /// `reportsStart` asks the Mac to say why the session's Claude isn't ready yet, which only a newer Kage understands.
  var chat: @Sendable (_ session: String, _ lastRow: DeviceChatLastRow?, _ reportsStart: Bool) -> MacChat
  var close: @Sendable () async -> Void
  var closed: @Sendable () async -> Void
  var files: @Sendable () -> MacFiles
  /// What a message of the session's Claude names, and what is below it when it is a folder.
  var named: @Sendable (_ session: String, _ file: DeviceNamedFile) -> MacFiles
  /// Returns once the session takes input; throws KageSSHError, or SessionWatchProblem.refused with the gate's text.
  var type: @Sendable (_ session: String) async throws -> MacAttachment
  /// Sends one message with `kage1 say` and returns the gate's answer, or its refusal before the message was sent.
  var say:
    @Sendable (_ session: String, _ message: DeviceSayMessage, _ permit: SendPermit) async throws -> KageSSHOutput
  /// Sends an image with `kage1 image` and returns its path on the Mac.
  var upload: @Sendable (_ format: DeviceImageFormat, _ image: Data, _ permit: SendPermit) async throws -> String
  /// How many times anything moved on a channel the app opened, never counting a reply to ``LinkHeartbeat``.
  var traffic: @Sendable () -> Int
  /// The whole lists of what the session's Claude asks through Kage's hook, each time it changed. With `listsCommands`
  /// also the shell commands it asks permission for, with `listsChanges` the file changes too, which only a newer Kage
  /// understands. With `tellsReasons` also why there is no card, where the Mac may tell, and with `listsPlans` the
  /// plans that wait for an answer, with `listsApprovals` also whether a plan can be approved.
  var requests:
    @Sendable (
      _ session: String, _ listsCommands: Bool, _ listsChanges: Bool, _ tellsReasons: Bool, _ listsPlans: Bool,
      _ listsApprovals: Bool
    ) -> AsyncThrowingStream<ClaudeRequestList, any Error> = { _, _, _, _, _, _ in
      AsyncThrowingStream { $0.finish(throwing: KageSSHError.closed) }
    }
  /// Sends one answer with `kage1 answer` and returns what the Mac wrote back, or its refusal.
  var answer:
    @Sendable (_ session: String, _ answer: ClaudeRequestAnswer, _ permit: SendPermit) async throws -> KageSSHOutput = {
      _, _, _ in throw KageSSHError.closed
    }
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
