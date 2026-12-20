import Darwin
import Foundation

@testable import supacode

nonisolated extension NamedFilesSetup {
  /// Bytes that differ everywhere, so a piece from another place shows.
  static func bytes(_ count: Int, seed: UInt64 = 1) -> Data {
    var random = SeededGenerator(state: seed)
    var data = Data(capacity: count + 8)
    while data.count < count { withUnsafeBytes(of: random.next()) { data.append(contentsOf: $0) } }
    return data.prefix(count)
  }

  func makeVideo(_ name: String, _ data: Data) throws -> String {
    let path = try disk.scratch.makeFile("home/" + name)
    try data.write(to: URL(filePath: path))
    return path
  }

  /// A file that is as long as asked and takes no room.
  func makeHollowVideo(_ name: String, size: Int64) throws -> String {
    let path = try disk.scratch.makeFile("home/" + name)
    guard truncate(path, off_t(size)) == 0 else { throw POSIXError(.EIO) }
    return path
  }

  func piece(
    _ path: String, below: String? = nil, from offset: Int64 = 0, maxBytes: Int64 = .max, of version: String? = nil
  ) throws -> NamedAnswer {
    let asked = try file(path, below: below)
    return NamedAnswer(
      try files().answer(.piece(id: 1, asked, from: offset, maxBytes: maxBytes, of: version)))
  }
}

nonisolated extension NamedAnswer {
  var piece: DeviceVideoPiece? {
    (try? RemoteFileWire.decode(RemoteFileResponse<DeviceVideoPiece>.self, from: line))?.result
  }
}

nonisolated extension DeviceGateStream {
  func piece(
    _ file: DeviceNamedFile, from offset: Int64 = 0, maxBytes: Int64 = DeviceVideoPiece.largest,
    of version: String? = nil
  ) async throws -> NamedAnswer? {
    try await answer(.piece(id: answers.count + 1, file, from: offset, maxBytes: maxBytes, of: version))
  }
}
