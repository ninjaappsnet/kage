import ArgumentParser
import Foundation

extension HostCommand {
  struct Device: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "device",
      abstract: "Add, list or remove the iPhones and iPads that may use this Mac's Kage.",
      subcommands: [Add.self, List.self, Remove.self, Pair.self]
    )

    static var registry: DeviceRegistry { DeviceRegistry(paths: paths) }

    static var paths: DevicePaths {
      let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
      return DevicePaths(home: URL(filePath: home, directoryHint: .isDirectory))
    }

    static func show(_ devices: [PairedDevice]) throws {
      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = .iso8601
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      for device in devices {
        print(String(bytes: try encoder.encode(device.withoutPush), encoding: .utf8) ?? "")
      }
    }
  }
}

extension HostCommand.Device {
  struct Add: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Give a device access to this Mac's Kage.")

    @Option(name: .long, help: "The device's name.")
    var name: String

    @Option(name: .long, help: "The device's view key (an ecdsa-sha2-nistp256 public key).")
    var viewKey: String

    @Option(name: .long, help: "The device's typing key (an ecdsa-sha2-nistp256 public key).")
    var typingKey: String

    func run() throws {
      guard let view = DeviceKey(viewKey), let typing = DeviceKey(typingKey) else {
        throw ValidationError("Both keys must be ecdsa-sha2-nistp256 public keys.")
      }
      guard let cli = Bundle.main.executableURL?.resolvingSymlinksInPath() else {
        throw ValidationError("Can't find Kage's own path.")
      }
      let device = try HostCommand.Device.registry.add(
        name: name, viewKey: view, typingKey: typing, cliPath: cli.path(percentEncoded: false))
      try HostCommand.Device.show([device])
    }
  }

  struct List: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List the devices, one line of JSON each.")

    func run() throws {
      try HostCommand.Device.show(HostCommand.Device.registry.devices())
    }
  }

  struct Remove: ParsableCommand {
    static let configuration = CommandConfiguration(
      abstract: "Take a device's access away and end its connections.")

    @Argument(help: "The device's id, as `host device list` prints it.")
    var id: String

    func run() throws {
      guard let id = UUID(uuidString: id) else { throw ValidationError("Not a device id.") }
      try HostCommand.Device.registry.remove(id)
    }
  }
}
