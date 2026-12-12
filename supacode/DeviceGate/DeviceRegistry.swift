import Darwin
import Foundation

nonisolated struct DevicePaths: Sendable {
  var home: URL

  var folder: URL { home.appending(path: ".kage", directoryHint: .isDirectory) }
  var registry: URL { folder.appending(path: "devices.json") }
  var lock: URL { folder.appending(path: "devices.lock") }
  var log: URL { folder.appending(path: "device-log.ndjson") }
  var sshFolder: URL { home.appending(path: ".ssh", directoryHint: .isDirectory) }
  var authorizedKeys: URL { sshFolder.appending(path: "authorized_keys") }

  func connections(_ id: UUID) -> URL {
    folder.appending(path: "device-connections/\(id.uuidString.lowercased())", directoryHint: .isDirectory)
  }
}

nonisolated enum DeviceRegistryProblem: LocalizedError, Equatable, Sendable {
  case invalidName
  case sameKeys
  case keyInUse
  case unsafeCLIPath
  case unknownDevice
  case fileFailed(String)

  var errorDescription: String? {
    switch self {
    case .invalidName: "A device name is 1 to 64 printable characters."
    case .sameKeys: "The view key and the typing key must differ."
    case .keyInUse: "One of these keys already has access to this Mac."
    case .unsafeCLIPath: "Kage's path has a quote or backslash in it, so a device can't be added."
    case .unknownDevice: "No such device."
    case .fileFailed(let path): "Can't write \(path)."
    }
  }
}

nonisolated enum DeviceConnectionStep: Sendable {
  case record
  case confirm
  case forget
  case end
}

nonisolated struct DeviceRegistry: Sendable {
  static let connectSteps: [DeviceConnectionStep] = [.record, .confirm]
  static let removeSteps: [DeviceConnectionStep] = [.forget, .end]

  nonisolated struct Contents: Codable, Equatable, Sendable {
    var devices: [PairedDevice] = []
    var createdAuthorizedKeys = false
  }

  let paths: DevicePaths
  var end: @Sendable (Set<ProcessIdentity>) -> Void = ProcessIdentity.end
  var observe: @Sendable (DeviceConnectionStep, UUID) -> Void = { _, _ in }

  func devices() throws -> [PairedDevice] { try load().devices }

  func add(
    name: String, viewKey: DeviceKey, typingKey: DeviceKey, cliPath: String, id: UUID = UUID(), now: Date = Date()
  ) throws -> PairedDevice {
    guard (1...64).contains(name.count), name.unicodeScalars.allSatisfy({ $0.properties.generalCategory != .control })
    else { throw DeviceRegistryProblem.invalidName }
    guard viewKey != typingKey else { throw DeviceRegistryProblem.sameKeys }
    guard DeviceAuthorizedKeys.isSafe(cliPath: cliPath) else { throw DeviceRegistryProblem.unsafeCLIPath }
    let device = PairedDevice(id: id, name: name, viewKey: viewKey, typingKey: typingKey, addedAt: now)
    try locked {
      let before = try load()
      let existing = try readIfPresent(paths.authorizedKeys)
      let current = existing ?? Data()
      guard ![viewKey, typingKey].contains(where: { DeviceAuthorizedKeys.mentions($0, in: current) }) else {
        throw DeviceRegistryProblem.keyInUse
      }
      var after = before
      after.devices.append(device)
      if existing == nil { after.createdAuthorizedKeys = true }
      try save(after)
      do {
        try makeFolder(paths.sshFolder)
        try PrivateFile.replace(
          paths.authorizedKeys, with: DeviceAuthorizedKeys.adding(device, cliPath: cliPath, to: current))
      } catch {
        try save(before)
        throw error
      }
    }
    return device
  }

  func remove(_ id: UUID) throws {
    for step in Self.removeSteps {
      try perform(step, id, process: getpid())
    }
  }

  func forget(_ id: UUID) throws {
    var contents = try load()
    guard contents.devices.contains(where: { $0.id == id }) else { throw DeviceRegistryProblem.unknownDevice }
    if let existing = try readIfPresent(paths.authorizedKeys) {
      let rest = DeviceAuthorizedKeys.removing(id, from: existing)
      if rest.isEmpty, contents.createdAuthorizedKeys {
        try FileManager.default.removeItem(at: PrivateFile.target(of: paths.authorizedKeys))
        contents.createdAuthorizedKeys = false
      } else {
        try PrivateFile.replace(paths.authorizedKeys, with: rest)
      }
    }
    contents.devices.removeAll { $0.id == id }
    try save(contents)
  }

  func connect(_ id: UUID, process: pid_t = getpid()) throws -> PairedDevice {
    do {
      var device: PairedDevice?
      for step in Self.connectSteps {
        device = try perform(step, id, process: process) ?? device
      }
      guard let device else { throw DeviceRegistryProblem.unknownDevice }
      return device
    } catch {
      disconnect(id, process: process)
      throw error
    }
  }

  @discardableResult
  func perform(_ step: DeviceConnectionStep, _ id: UUID, process: pid_t) throws -> PairedDevice? {
    observe(step, id)
    switch step {
    case .record: try record(id, process: process)
    case .confirm: return try confirm(id)
    case .forget: try locked { try forget(id) }
    case .end: endConnections(id)
    }
    return nil
  }

  func record(_ id: UUID, process: pid_t) throws {
    let folder = paths.connections(id)
    try makeFolder(folder)
    removeEnded(in: folder)
    let identities = [("gate", ProcessIdentity.of(process)), ("sshd", ProcessIdentity.sshServer(of: process))]
    for case (let kind, let identity?) in identities {
      try PrivateFile.replace(
        folder.appending(path: "\(kind)-\(identity.pid).json"), with: try JSONEncoder().encode([identity]))
    }
  }

  func confirm(_ id: UUID) throws -> PairedDevice {
    guard let device = try load().devices.first(where: { $0.id == id }) else {
      throw DeviceRegistryProblem.unknownDevice
    }
    return device
  }

  func disconnect(_ id: UUID, process: pid_t = getpid()) {
    try? FileManager.default.removeItem(at: paths.connections(id).appending(path: "gate-\(process).json"))
  }

  func endConnections(_ id: UUID) {
    let folder = paths.connections(id)
    end(Set(connectionFiles(in: folder).flatMap(\.identities)))
    try? FileManager.default.removeItem(at: folder)
  }

  private func removeEnded(in folder: URL) {
    for file in connectionFiles(in: folder) where !file.identities.contains(where: \.isRunning) {
      try? FileManager.default.removeItem(at: file.url)
    }
  }

  private func connectionFiles(in folder: URL) -> [(url: URL, identities: [ProcessIdentity])] {
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    let records = files.filter { file in
      let name = file.lastPathComponent
      return (name.hasPrefix("gate-") || name.hasPrefix("sshd-")) && name.hasSuffix(".json")
    }
    return records.map { file in
      (file, (try? JSONDecoder().decode([ProcessIdentity].self, from: Data(contentsOf: file))) ?? [])
    }
  }

  private func load() throws -> Contents {
    guard let data = try readIfPresent(paths.registry) else { return Contents() }
    return try JSONDecoder().decode(Contents.self, from: data)
  }

  private func save(_ contents: Contents) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try makeFolder(paths.folder)
    try PrivateFile.replace(paths.registry, with: try encoder.encode(contents))
  }

  private func readIfPresent(_ url: URL) throws -> Data? {
    do {
      return try Data(contentsOf: url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    }
  }

  private func makeFolder(_ url: URL) throws {
    try FileManager.default.createDirectory(
      at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  }

  private func locked<Value>(_ body: () throws -> Value) throws -> Value {
    try makeFolder(paths.folder)
    let path = paths.lock.path(percentEncoded: false)
    let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard descriptor >= 0, flock(descriptor, LOCK_EX) == 0 else { throw DeviceRegistryProblem.fileFailed(path) }
    defer { close(descriptor) }
    return try body()
  }
}

nonisolated enum PrivateFile {
  static func target(of url: URL) -> URL {
    var current = url
    for _ in 0..<16 {
      guard let link = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path(percentEncoded: false))
      else { return current }
      current = URL(filePath: link, relativeTo: current.deletingLastPathComponent()).absoluteURL
    }
    return current
  }

  static func replace(_ url: URL, with data: Data) throws {
    let target = target(of: url)
    let temporary = target.deletingLastPathComponent()
      .appending(path: ".\(target.lastPathComponent).\(UUID().uuidString)")
    let path = temporary.path(percentEncoded: false)
    let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw DeviceRegistryProblem.fileFailed(path) }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: data)
      try handle.synchronize()
      guard rename(path, target.path(percentEncoded: false)) == 0 else {
        throw DeviceRegistryProblem.fileFailed(target.path(percentEncoded: false))
      }
    } catch {
      unlink(path)
      throw error
    }
  }
}
