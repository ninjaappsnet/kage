import CryptoKit
import Foundation
import NIOSSH
import Testing

@testable import KageMobileKit

struct PairedPhone: Sendable {
  private actor Turns {
    private var last: Task<PairedPhone, any Error>?

    func pair(_ name: String) async throws -> PairedPhone {
      let before = last
      let mine = Task {
        _ = await before?.result
        return try await PairedPhone.pairNow(name)
      }
      last = mine
      return try await mine.value
    }
  }

  let bench: KageE2E
  let mac: PairedMac
  let keys: DeviceKeys
  let deviceID: UUID
  let gateCommand: String

  private static let turns = Turns()
  private static let pairing = Task { try await turns.pair("Live iPhone") }

  static func paired() async throws -> PairedPhone { try await pairing.value }

  static func pair(_ name: String) async throws -> PairedPhone { try await turns.pair(name) }

  private static func pairNow(_ name: String) async throws -> PairedPhone {
    let bench = try KageE2E()
    let invite = try #require(DevicePairingInvite(text: try await bench.openPairingWindow()))
    let endpoint = MacEndpoint(
      addresses: invite.addresses, port: invite.port, user: invite.user, hostKeys: invite.hostKeys)
    let keys = SoftwareDeviceKeys.make()
    let request = DevicePairingRequest(name: name, view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    let pairingKey = NIOSSHPrivateKey(p256Key: try P256.Signing.PrivateKey(rawRepresentation: invite.key))
    let asked = try await KageSSH.run(request.command, on: endpoint, key: pairingKey, permit: SendPermit())
    try #require(asked.exitStatus == 0)
    let code = DevicePairingCode.code(pairingID: invite.id, view: keys.view.deviceKey, typing: keys.typing.deviceKey)
    try #require(try await bench.typeCodeAtMac(code) == "added")
    let lines = try String(contentsOf: bench.folder.appending(path: "h/.ssh/authorized_keys"), encoding: .utf8)
    let line = try #require(lines.split(separator: "\n").first { $0.contains(keys.view.deviceKey.blob) })
    let command = try #require(line.firstMatch(of: /command="([^"]+)"/)).output.1
    let deviceID = try #require(try bench.deviceIDs(withViewKey: keys.view.deviceKey).first)
    let mac = PairedMac(id: invite.id, macName: invite.macName, endpoint: endpoint, pairedAt: .now)
    return PairedPhone(bench: bench, mac: mac, keys: keys, deviceID: deviceID, gateCommand: String(command))
  }
}
