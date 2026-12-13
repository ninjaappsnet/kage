import ArgumentParser
import Foundation

extension HostCommand.Device {
  struct Pair: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "pair",
      abstract: "Pair an iPhone or iPad by the QR code it scans and the code it then shows.",
      subcommands: [Start.self, Confirm.self, Cancel.self]
    )

    static var pairing: DevicePairing { DevicePairing(registry: HostCommand.Device.registry) }

    static func cliPath() throws -> String {
      guard let cli = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
        throw ValidationError("Can't find Kage's own path.")
      }
      return cli.path(percentEncoded: false)
    }

    static func window(_ id: String) throws -> UUID {
      guard let window = UUID(uuidString: id) else {
        try pairing.sweep()
        throw ValidationError("Not a pairing window id.")
      }
      return window
    }
  }
}

extension HostCommand.Device.Pair {
  struct Start: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Open a 5-minute pairing window and print the invite the QR code carries.")

    @Option(name: .customLong("address"), help: "An address the device reaches this Mac at. Repeat for more.")
    var addresses: [String] = []

    @Option(name: .long, help: "This Mac's SSH port.")
    var port = 22

    @Option(name: .customLong("host-key-file"), help: "An SSH host public key file. Repeat for more.")
    var hostKeyFiles: [String] = []

    @Flag(name: .long, help: "Print one line of JSON with the window's id and the invite.")
    var json = false

    private struct Output: Encodable {
      var id: UUID
      var invite: String
    }

    func run() throws {
      let addresses = addresses.isEmpty ? DevicePairingHostInfo.addresses() : addresses
      let hostKeys =
        hostKeyFiles.isEmpty
        ? DevicePairingHostInfo.hostKeys()
        : hostKeyFiles.compactMap { DevicePairingHostInfo.hostKey(file: URL(filePath: $0)) }
      let host = DevicePairingHost(
        macName: DevicePairingHostInfo.macName(), user: NSUserName(), port: port, addresses: addresses,
        hostKeys: hostKeys)
      let invite = try HostCommand.Device.Pair.pairing.start(host: host, cliPath: HostCommand.Device.Pair.cliPath())
      guard json else {
        print(invite.text)
        return
      }
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      print(String(bytes: try encoder.encode(Output(id: invite.id, invite: invite.text)), encoding: .utf8) ?? "")
    }
  }

  struct Confirm: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Add the device that shows this code, and close the window.")

    @Argument(help: "The pairing window's id, as `pair start` prints it.")
    var id: String

    @Option(name: .long, help: "The 6-digit code the device shows.")
    var code: String

    func run() throws {
      let device = try HostCommand.Device.Pair.pairing.confirm(
        HostCommand.Device.Pair.window(id), code: code, cliPath: HostCommand.Device.Pair.cliPath())
      try HostCommand.Device.show([device])
    }
  }

  struct Cancel: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Close a pairing window without adding a device.")

    @Argument(help: "The pairing window's id, as `pair start` prints it.")
    var id: String

    func run() throws {
      try HostCommand.Device.Pair.pairing.cancel(HostCommand.Device.Pair.window(id))
    }
  }
}
