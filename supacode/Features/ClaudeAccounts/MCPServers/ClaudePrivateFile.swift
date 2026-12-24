import ConcurrencyExtras
import Dependencies
import Foundation
import SupacodeSettingsShared

/// Where the files that hold servers' settings are read and written: readable by their owner only.
nonisolated struct ClaudePrivateFileStorage: Sendable {
  var load: @Sendable (URL) throws -> Data
  var save: @Sendable (Data, URL) throws -> Void
  var remove: @Sendable (URL) throws -> Void
  /// The names in a folder; none when it doesn't exist.
  var names: @Sendable (URL) -> [String]

  static func inMemory() -> Self {
    let files = LockIsolated<[URL: Data]>([:])
    return Self(
      load: { url in
        guard let data = files.value[url] else { throw CocoaError(.fileReadNoSuchFile) }
        return data
      },
      save: { data, url in files.withValue { $0[url] = data } },
      remove: { url in files.withValue { $0[url] = nil } },
      names: { folder in
        files.value.keys.filter { $0.deletingLastPathComponent().path == folder.path }.map(\.lastPathComponent)
      }
    )
  }
}

nonisolated enum ClaudePrivateFileStorageKey: DependencyKey {
  static var liveValue: ClaudePrivateFileStorage {
    ClaudePrivateFileStorage(
      load: { try Data(contentsOf: $0) },
      save: { data, url in
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PrivateFile.replace(url, with: data)
      },
      remove: { try FileManager.default.removeItem(at: $0) },
      names: { (try? FileManager.default.contentsOfDirectory(atPath: $0.path(percentEncoded: false))) ?? [] }
    )
  }
  static var previewValue: ClaudePrivateFileStorage { .inMemory() }
  static var testValue: ClaudePrivateFileStorage { .inMemory() }
}

nonisolated extension DependencyValues {
  var claudePrivateFileStorage: ClaudePrivateFileStorage {
    get { self[ClaudePrivateFileStorageKey.self] }
    set { self[ClaudePrivateFileStorageKey.self] = newValue }
  }
}

nonisolated struct ClaudePrivateFile<Value: Codable & Sendable>: Sendable {
  let url: URL
  /// What takes the place of a file that can't be understood.
  let empty: Value

  /// Nil when there is none. One that can't be understood is moved aside first, so nothing in it is lost.
  func load() throws -> Value? {
    @Dependency(\.claudePrivateFileStorage) var storage
    let data: Data
    do {
      data = try storage.load(url)
    } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
      return nil
    }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    if let value = try? decoder.decode(Value.self, from: data) { return value }
    @Dependency(\.date.now) var now
    try storage.save(data, folder.appending(path: "\(asidePrefix)\(Int(now.timeIntervalSince1970))"))
    try save(empty)
    return nil
  }

  func save(_ value: Value) throws {
    @Dependency(\.claudePrivateFileStorage) var storage
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    try storage.save(try encoder.encode(value), url)
  }

  /// Files moved aside go when what they held would have gone.
  func dropExpiredAside(on date: Date) throws {
    @Dependency(\.claudePrivateFileStorage) var storage
    for name in storage.names(folder) where name.hasPrefix(asidePrefix) {
      guard let moved = TimeInterval(name.dropFirst(asidePrefix.count)) else { continue }
      if Date(timeIntervalSince1970: moved + ClaudeMCPRemovedServers.timeKept) <= date {
        try storage.remove(folder.appending(path: name))
      }
    }
  }

  private var folder: URL { url.deletingLastPathComponent() }
  private var asidePrefix: String { "\(url.lastPathComponent).unreadable-" }
}
