import CryptoKit
import Foundation
import NIOSSH
import Testing

@testable import KageMobileKit

struct PairedPhone: Sendable {
  let mac: PairedMac
  let keys: DeviceKeys
  let gateCommand: String

  private static let pairing = Task { try await pair() }

  static func paired() async throws -> PairedPhone { try await pairing.value }

  private static func pair() async throws -> PairedPhone {
    let host = try KageE2E()
    let invite = try #require(DevicePairingInvite(text: try await host.openPairingWindow()))
    let endpoint = MacEndpoint(
      addresses: invite.addresses, port: invite.port, user: invite.user, hostKeys: invite.hostKeys)
    let keys = SoftwareDeviceKeys.make()
    let request = DevicePairingRequest(name: "Live iPhone", view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: invite.key))
    let asked = try await KageSSH.run(request.command, on: endpoint, key: pairingKey)
    try #require(asked.exitStatus == 0)
    let code = DevicePairingCode.code(pairingID: invite.id, view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    try #require(try await host.typeCodeAtMac(code) == "added")
    let lines = try String(contentsOf: host.folder.appending(path: "h/.ssh/authorized_keys"), encoding: .utf8)
    let line = try #require(lines.split(separator: "\n").first { $0.contains(keys.view.deviceKey.blob) })
    let command = try #require(line.firstMatch(of: /command="([^"]+)"/)).output.1
    let mac = PairedMac(id: invite.id, macName: invite.macName, endpoint: endpoint, pairedAt: .now)
    return PairedPhone(mac: mac, keys: keys, gateCommand: String(command))
  }
}
