import Foundation

/// One thing to look at: a path a message of Claude names, or something below a folder it names.
nonisolated struct DeviceNamedFile: Equatable, Hashable, Sendable {
  var conversation: String
  var entry: String
  var path: String
  var below: String?
}

/// A request line of `kage1 named`. The answers are those of the files protocol (`RemoteFileResponse`).
nonisolated struct DeviceNamedFilesRequest: Codable, Equatable, Sendable {
  static let longestLine = 64 << 10

  var id: Int
  var operation: RemoteFileOperation
  var conversation: String?
  var entry: String?
  var named: String?
  var below: String?
  var showHidden: Bool?
  var maxBytes: Int64?
  /// Set for a piece of a video, which starts here.
  var offset: Int64?
  /// The version of the file the pieces before were of.
  var version: String?

  private enum CodingKeys: String, CodingKey {
    case id
    case operation = "op"
    case conversation
    case entry
    case named
    case below
    case showHidden
    case maxBytes
    case offset
    case version
  }

  static func hello(id: Int) -> Self { Self(id: id, operation: .hello) }

  static func list(id: Int, _ file: DeviceNamedFile, showHidden: Bool) -> Self {
    var request = Self(id: id, .list, file)
    request.showHidden = showHidden
    return request
  }

  static func stat(id: Int, _ file: DeviceNamedFile) -> Self { Self(id: id, .stat, file) }

  static func read(id: Int, _ file: DeviceNamedFile, maxBytes: Int64) -> Self {
    var request = Self(id: id, .read, file)
    request.maxBytes = maxBytes
    return request
  }

  static func piece(
    id: Int, _ file: DeviceNamedFile, from offset: Int64, maxBytes: Int64, of version: String?
  ) -> Self {
    var request = Self.read(id: id, file, maxBytes: maxBytes)
    request.offset = offset
    request.version = version
    return request
  }

  var file: DeviceNamedFile? {
    guard let conversation, let entry, let named else { return nil }
    return DeviceNamedFile(conversation: conversation, entry: entry, path: named, below: below)
  }
}

nonisolated extension DeviceNamedFilesRequest {
  init(id: Int, operation: RemoteFileOperation) {
    self.id = id
    self.operation = operation
  }

  init(id: Int, _ operation: RemoteFileOperation, _ file: DeviceNamedFile) {
    self.init(id: id, operation: operation)
    conversation = file.conversation
    entry = file.entry
    named = file.path
    below = file.below
  }
}
