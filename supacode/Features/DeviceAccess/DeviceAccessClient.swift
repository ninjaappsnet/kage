import ComposableArchitecture
import Foundation

nonisolated struct DeviceAccessOffer: Equatable, Sendable {
  var id: UUID
  var inviteText: String
  var expiresAt: Date
}

nonisolated struct DeviceAccessClient: Sendable {
  var devices: @Sendable () async throws -> [PairedDevice]
  var removeDevice: @Sendable (_ id: UUID) async throws -> Void
  var startPairing: @Sendable () async throws -> DeviceAccessOffer
  var confirmPairing: @Sendable (_ id: UUID, _ code: String) async throws -> PairedDevice
  var cancelPairing: @Sendable (_ id: UUID) async throws -> Void
  var sweepExpiredPairings: @Sendable () async throws -> Void
}

nonisolated struct DeviceAccessLive: Sendable {
  static let sshPort = 22

  static let app = DeviceAccessLive(
    home: URL(
      filePath: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory(), directoryHint: .isDirectory),
    cliPath: Bundle.main.bundleURL
      .appending(path: "Contents/Resources/bin/supacode", directoryHint: .notDirectory).path(percentEncoded: false),
    host: {
      DevicePairingHost(
        macName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
        user: NSUserName(),
        port: sshPort,
        addresses: DevicePairingHostInfo.addresses(),
        hostKeys: DevicePairingHostInfo.hostKeys()
      )
    },
    isRemoteLoginOn: { DevicePairingHostInfo.remoteLoginEnabled(port: $0) }
  )

  var home: URL
  var cliPath: String
  var host: @Sendable () -> DevicePairingHost
  var isRemoteLoginOn: @Sendable (Int) -> Bool

  var client: DeviceAccessClient {
    DeviceAccessClient(
      devices: { try registry.devices().map(\.withoutPush) },
      removeDevice: { try registry.remove($0) },
      startPairing: {
        let invite = try pairing.start(host: host(), cliPath: cliPath)
        return DeviceAccessOffer(id: invite.id, inviteText: invite.text, expiresAt: invite.expiresAt)
      },
      confirmPairing: { id, code in try pairing.confirm(id, code: code, cliPath: cliPath) },
      cancelPairing: { try pairing.cancel($0) },
      sweepExpiredPairings: { try pairing.sweep() }
    )
  }

  private var registry: DeviceRegistry { DeviceRegistry(paths: DevicePaths(home: home)) }

  private var pairing: DevicePairing {
    var pairing = DevicePairing(registry: registry)
    pairing.isRemoteLoginOn = isRemoteLoginOn
    return pairing
  }
}

nonisolated extension DeviceAccessClient: DependencyKey {
  static let liveValue = DeviceAccessLive.app.client

  static let testValue = DeviceAccessClient(
    devices: unimplemented("DeviceAccessClient.devices"),
    removeDevice: unimplemented("DeviceAccessClient.removeDevice"),
    startPairing: unimplemented("DeviceAccessClient.startPairing"),
    confirmPairing: unimplemented("DeviceAccessClient.confirmPairing"),
    cancelPairing: unimplemented("DeviceAccessClient.cancelPairing"),
    sweepExpiredPairings: unimplemented("DeviceAccessClient.sweepExpiredPairings")
  )
}

nonisolated extension DependencyValues {
  var deviceAccessClient: DeviceAccessClient {
    get { self[DeviceAccessClient.self] }
    set { self[DeviceAccessClient.self] = newValue }
  }
}
