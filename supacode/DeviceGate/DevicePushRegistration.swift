import Darwin
import Foundation

/// A device's entry at Apple. ``keyID`` changes only with the key, ``registrationID`` with every registering.
nonisolated struct DevicePushRegistration: Codable, Hashable, Sendable {
  var registrationID: UUID
  var token: Data
  var environment: DevicePushEnvironment
  var publicKey: Data
  var keyID: UUID
}

/// Why Apple ended a registration.
nonisolated struct DevicePushEnd: Codable, Hashable, Sendable {
  var reason: String
  var date: Date
}

nonisolated extension PairedDevice {
  var withoutPush: PairedDevice {
    var device = self
    device.push = nil
    device.pushEnd = nil
    return device
  }
}

nonisolated extension [PairedDevice] {
  /// One record at most holds a token: the one that registered with it last.
  func takingOver(_ token: Data, for id: UUID) -> [PairedDevice] {
    map { $0.id != id && $0.push?.token == token ? $0.withoutPush : $0 }
  }
}

nonisolated extension DeviceRegistry {
  func changePush(_ change: DevicePushChange, of id: UUID, makeID: () -> UUID = UUID.init) throws {
    try locked {
      var contents = try load()
      guard let index = contents.devices.firstIndex(where: { $0.id == id }) else {
        throw DeviceRegistryProblem.unknownDevice
      }
      let before = contents.devices[index].push
      contents.devices[index].pushEnd = nil
      switch change {
      case .register(let address):
        let sameKey = before?.publicKey == address.publicKey ? before?.keyID : nil
        contents.devices[index].push = DevicePushRegistration(
          registrationID: makeID(), token: address.token, environment: address.environment,
          publicKey: address.publicKey, keyID: sameKey ?? makeID())
        contents.devices = contents.devices.takingOver(address.token, for: id)
      case .turnOff: contents.devices[index].push = nil
      }
      try save(contents)
    }
  }

  /// The devices, while nobody else can change them. Nil, at once, when somebody else has the lock.
  func whileFree<Value>(_ body: ([PairedDevice]) throws -> Value) throws -> Value? {
    try makeFolder(paths.folder)
    let path = paths.lock.path(percentEncoded: false)
    let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard descriptor >= 0 else { throw DeviceRegistryProblem.fileFailed(path) }
    defer { close(descriptor) }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      guard errno == EWOULDBLOCK else { throw DeviceRegistryProblem.fileFailed(path) }
      return nil
    }
    return try body(load().devices)
  }

  /// False when somebody else has the lock.
  func endPush(of id: UUID, registration: UUID, _ end: DevicePushEnd) throws -> Bool {
    try whileFree { _ in
      var contents = try load()
      guard let index = contents.devices.firstIndex(where: { $0.id == id }),
        contents.devices[index].push?.registrationID == registration
      else { return }
      contents.devices[index].push = nil
      contents.devices[index].pushEnd = end
      try save(contents)
    } != nil
  }
}

/// The events on their way, readable by this user only. It holds sealed messages and no address.
nonisolated struct DevicePushOutboxFile: Sendable {
  var paths: DevicePaths

  private var url: URL { paths.folder.appending(path: "push-outbox.json") }

  func load<Contents: Decodable>() throws -> Contents? {
    guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
    return try JSONDecoder().decode(Contents.self, from: Data(contentsOf: url))
  }

  func save(_ contents: some Encodable, isEmpty: Bool) throws {
    guard !isEmpty || FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
    try DeviceRegistry(paths: paths).makeFolder(paths.folder)
    try PrivateFile.replace(url, with: JSONEncoder().encode(contents))
  }
}
