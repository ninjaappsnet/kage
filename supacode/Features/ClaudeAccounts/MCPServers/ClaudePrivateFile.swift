import Dependencies
import Foundation
import SupacodeSettingsShared

/// Where the files that hold servers' settings are read and written: readable by their owner only.
nonisolated enum ClaudePrivateFileStorageKey: DependencyKey {
  static var liveValue: SettingsFileStorage {
    SettingsFileStorage(
      load: { try Data(contentsOf: $0) },
      save: { data, url in
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PrivateFile.replace(url, with: data)
      }
    )
  }
  static var previewValue: SettingsFileStorage { .inMemory() }
  static var testValue: SettingsFileStorage { .inMemory() }
}

nonisolated extension DependencyValues {
  var claudePrivateFileStorage: SettingsFileStorage {
    get { self[ClaudePrivateFileStorageKey.self] }
    set { self[ClaudePrivateFileStorageKey.self] = newValue }
  }
}

nonisolated struct ClaudePrivateFile<Value: Codable & Sendable>: Sendable {
  let url: URL

  /// Nil when there is none. One that can't be understood is copied aside first, so nothing in it is lost.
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
    try storage.save(data, aside)
    return nil
  }

  func save(_ value: Value) throws {
    @Dependency(\.claudePrivateFileStorage) var storage
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    try storage.save(try encoder.encode(value), url)
  }

  private var aside: URL {
    @Dependency(\.date.now) var now
    return url.deletingLastPathComponent()
      .appending(path: "\(url.lastPathComponent).unreadable-\(Int(now.timeIntervalSince1970))")
  }
}
