import AppKit
import Dependencies
import Foundation
import Network
import SupacodeSettingsShared

/// The only file here that reaches the disk, Apple and the rest of this Mac.
extension PushStorage {
  static func live(home: URL) -> PushStorage {
    let paths = DevicePaths(home: home)
    let registry = DeviceRegistry(paths: paths)
    let file = DevicePushOutboxFile(paths: paths)
    return PushStorage(
      devices: { try registry.devices() },
      whileFree: { body in try registry.whileFree(body) != nil },
      endPush: { try registry.endPush(of: $0, registration: $1, $2) },
      load: { try file.load() },
      save: { try file.save($0, isEmpty: $0.isEmpty) }
    )
  }
}

@MainActor
enum PushLaunch {
  private static let logger = SupaLogger("Push")
  private static var center: PushCenter?
  private static let network = NWPathMonitor()

  nonisolated static func shouldRun(environment: [String: String]) -> Bool {
    environment[PushKeyPlace.testHostVariable] == nil
  }

  static func run() {
    guard shouldRun(environment: ProcessInfo.processInfo.environment) else { return }
    start(home: DeviceAccessLive.app.home)
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
    ) { _ in
      MainActor.assumeIsolated { center?.woke() }
    }
    network.pathUpdateHandler = { path in
      guard path.status == .satisfied else { return }
      Task { @MainActor in center?.woke() }
    }
    network.start(queue: .main)
  }

  /// Until then no report goes anywhere. Again: as if Kage had quit and come back.
  @discardableResult
  static func start(home: URL) -> PushCenter {
    center?.stop()
    let new = PushCenter(storage: .live(home: home)) { logger.error($0) }
    center = new
    new.start()
    return new
  }

  fileprivate static func reported(_ report: ProgramStatusReport, _ tab: ClaudeTab, _ isOnScreen: () -> Bool) {
    center?.reported(report, in: tab, isOnScreen: isOnScreen)
  }

  fileprivate static func promptReturned(_ tab: ClaudeTab) { center?.promptReturned(in: tab) }

  fileprivate static func keyChanged() { center?.keyChanged() }
}

nonisolated extension ClaudeNewsClient: DependencyKey {
  static let liveValue = ClaudeNewsClient(
    reported: { PushLaunch.reported($0, $1, $2) }, promptReturned: { PushLaunch.promptReturned($0) })
}

nonisolated extension ApplePushClient: DependencyKey {
  static let liveValue = live(server: ApplePushSession.server)

  static func live(server: @escaping @Sendable (DevicePushEnvironment) -> URL) -> ApplePushClient {
    let session = ApplePushSession(server: server)
    return ApplePushClient { await session.send($0, $1) }
  }
}

nonisolated extension MacScreenClient: DependencyKey {
  static let liveValue = MacScreenClient { MacScreen.look(at: $0) }
}

nonisolated extension ClaudeAnswerClient: DependencyKey {
  static let liveValue = live(home: DeviceAccessLive.app.home, sessions: ZmxSocketBudget.socketDir())

  static func live(home: URL, sessions: String) -> ClaudeAnswerClient {
    ClaudeAnswerClient { surface in
      let session = ZmxSessionID.make(surfaceID: surface)
      return await ClaudeAnswer.wait(
        for: { ClaudeProcess.running(in: session, reported: nil, socket: sessions + "/" + session, home: home) },
        pause: { try await Task.sleep(for: .milliseconds(50)) })
    }
  }
}

nonisolated extension PushKeyClient: DependencyKey {
  static let liveValue = PushKeyPlace.choose(
    environment: ProcessInfo.processInfo.environment, bundleIdentifier: Bundle.main.bundleIdentifier
  ).client()
}

nonisolated extension PushSettingsClient: DependencyKey {
  static let liveValue = live(home: DeviceAccessLive.app.home, keys: PushKeyClient.liveValue) {
    await PushLaunch.keyChanged()
  }

  static func live(
    home: URL, keys: PushKeyClient, keyChanged: @escaping @Sendable () async -> Void
  ) -> PushSettingsClient {
    let registry = DeviceRegistry(paths: DevicePaths(home: home))
    return PushSettingsClient(
      load: {
        let key = try await keys.load()
        return PushSettings(
          key: key.map { PushSettings.Key(keyID: $0.keyID, teamID: $0.teamID) },
          devices: try registry.devices().map(PushSettings.Device.init))
      },
      checkFile: { _ = try ApplePushKey.pem(in: Data(contentsOf: $0)) },
      addKey: { url, keyID, teamID in
        try await keys.save(ApplePushKey(file: Data(contentsOf: url), keyID: keyID, teamID: teamID))
        await keyChanged()
      },
      removeKey: {
        try await keys.remove()
        await keyChanged()
      }
    )
  }
}
