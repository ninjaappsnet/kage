#if DEBUG
  import ComposableArchitecture
  import CryptoKit
  import Foundation
  import NIOSSH
  import Synchronization

  /// Throwaway: the real app over made-up Macs, read from the folder in KageSample.
  public enum SampleLaunch {
    @MainActor
    public static func store(deviceName: String) -> StoreOf<AppFeature>? {
      let environment = ProcessInfo.processInfo.environment
      guard let folder = environment["KageSample"], !folder.isEmpty else { return nil }
      let names = (environment["KageSampleMacs"] ?? "studio,book,mini").split(separator: ",").map(String.init)
      let offline = environment["KageSampleOffline"] ?? "mini"
      let everAnswered = environment["KageSampleNeverAnswered"] == nil
      let kept = Mutex<Data?>(nil)
      let answered = LockIsolated(Set<String>())
      let list = PairedMacList(
        keychain: PairedMacsKeychain(
          read: { _, _ in kept.withLock { $0 } }, add: { item in kept.withLock { $0 = item.data } },
          update: { item in kept.withLock { $0 = item.data } }, delete: { _, _ in kept.withLock { $0 = nil } }),
        service: "sample")
      for name in names {
        _ = try? list.add(
          PairedMac(
            id: UUID(), macName: title(name),
            endpoint: MacEndpoint(
              addresses: ["192.0.2.1"], port: 22, user: "sample",
              hostKeys: ["ssh-ed25519 " + Data(name.utf8).base64EncodedString()]), pairedAt: .now))
      }
      let keys = DeviceKeys(view: key(), typing: key())
      return AppFeature.store(deviceName: deviceName) {
        $0.biometrics = BiometricsClient(unlock: { _ in BiometricPass() })
        $0.pairedMacList = list
        $0.deviceKeys = DeviceKeysClient(keys: { keys }, freshKeys: { keys }, unlocked: { _ in keys })
        $0.macLink = MacLinkClient(open: { endpoint, _ in
          let name = names.first { endpoint.hostKeys[0].hasSuffix(Data($0.utf8).base64EncodedString()) } ?? ""
          try await Task.sleep(for: .milliseconds(300))
          if name == environment["KageSampleRefused"] { throw KageSSHError.notAccepted }
          let isOffline = name == offline
          if isOffline, !everAnswered || answered.value.contains(name) { throw KageSSHError.unreachable }
          let data = try Data(contentsOf: URL(filePath: "\(folder)/\(name).json"))
          answered.withValue { _ = $0.insert(name) }
          let later = environment["KageSampleLater"] == nil ? nil : try? Data(contentsOf: URL(filePath: "\(folder)/\(name)-later.json"))
          return link(data, later: later, closesAfter: isOffline ? .seconds(1) : .seconds(86_400))
        })
      }
    }

    private static func title(_ name: String) -> String {
      ["old": "iMac in the Hall", "studio": "Mac Studio", "book": "MacBook Pro 16 of the Design Room", "mini": "Mac mini in the Office"][name]
        ?? "MacBook Air"
    }

    private static func key() -> EnclaveKey {
      let key = P256.Signing.PrivateKey()
      return EnclaveKey(wrappedBlob: Data(), signingKey: NIOSSHPrivateKey(p256Key: key), publicKey: key.publicKey)
    }

    private static func link(_ snapshot: Data, later: Data?, closesAfter time: Duration) -> MacLink {
      let start = Date.now
      return MacLink(
        run: { request in
          guard request == .snapshot else { throw KageSSHError.closed }
          return KageSSHOutput(exitStatus: 0, output: Date.now.timeIntervalSince(start) > 15 ? later ?? snapshot : snapshot)
        },
        watch: { _ in AsyncThrowingStream { _ in } },
        chat: { _, _, _ in
          MacChat(
            frames: AsyncThrowingStream { frames in
              frames.yield(.opened(talk))
            }, ask: { _ in })
        },
        close: {}, closed: { try? await Task.sleep(for: time) },
        files: { noFiles }, named: { _, _ in noFiles },
        type: { _ in throw KageSSHError.closed }, say: { _, _ in throw KageSSHError.closed },
        upload: { _, _ in throw KageSSHError.closed }, traffic: { 0 },
        requests: { _, _, _ in AsyncThrowingStream { _ in } })
    }

    private static let noFiles = MacFiles(
      list: { _, _ in throw KageSSHError.closed }, stat: { _ in throw KageSSHError.closed },
      read: { _, _ in throw KageSSHError.closed })

    private static let talk = DeviceChatPage(
      conversation: "sample", from: 0, upTo: 40,
      entries: [
        DeviceChatEntry(id: "0.0", kind: .user(text: "Please look at the failing step first.", images: 0), isCut: false),
        DeviceChatEntry(
          id: "10.0",
          kind: .assistant(text: "The step fails because the old total is kept. I'd recalculate it when the coupon ends."),
          isCut: false),
      ], mark: "sample")
  }
#endif
