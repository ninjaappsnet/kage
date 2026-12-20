import Foundation

/// A Mac's files as its gate shows them to a paired device: they can be looked at, never changed.
struct MacFiles: Sendable {
  typealias Pieces =
    @Sendable (_ video: String, _ bytes: Range<Int64>, _ version: String?) async throws -> DeviceVideoPiece

  var list: @Sendable (_ folder: String, _ showsHidden: Bool) async throws -> [RemoteFileListResult.Entry]
  var stat: @Sendable (_ path: String) async throws -> RemoteFileStatResult
  var read: @Sendable (_ file: String, _ largest: Int64) async throws -> RemoteFileReadResult
  /// Nil where videos aren't played.
  var pieces: Pieces?
}

/// Whose files a channel shows: those of the Mac's projects, or what one message of Claude names.
enum MacFilesSource: Hashable, Sendable {
  case projects
  case named(session: String, DeviceNamedFile)

  var channel: DeviceGateRequest {
    switch self {
    case .projects: DeviceGateRequest.files
    case .named(let session, _): DeviceGateRequest.named(session: session)
    }
  }
}

enum MacFilesRequest: Equatable, Sendable {
  case hello
  case list(folder: String, showsHidden: Bool)
  case stat(path: String)
  case read(file: String, largest: Int64)
  /// The version is nil for the first piece.
  case piece(file: String, bytes: Range<Int64>, version: String?)

  func line(id: Int, of source: MacFilesSource = .projects) throws -> Data {
    let request: any Encodable =
      switch source {
      case .projects: try inProjects(id)
      case .named(_, let file): try below(file, id)
      }
    return try RemoteFileWire.encodeLine(request) + Data([MacFilesChannel.lineEnd])
  }

  private func inProjects(_ id: Int) throws -> RemoteFileRequest {
    switch self {
    case .hello: .hello(id: id)
    case .list(let folder, let showsHidden): .list(id: id, path: folder, showHidden: showsHidden)
    case .stat(let path): .stat(id: id, path: path)
    case .read(let file, let largest): .read(id: id, path: file, maxBytes: largest)
    case .piece: throw RemoteFileError(code: .permission, message: "Only what Claude names can be played.")
    }
  }

  private func below(_ named: DeviceNamedFile, _ id: Int) throws -> DeviceNamedFilesRequest {
    switch self {
    case .hello: .hello(id: id)
    case .list(let folder, let showsHidden): .list(id: id, try named.place(of: folder), showHidden: showsHidden)
    case .stat(let path): .stat(id: id, try named.place(of: path))
    case .read(let file, let largest): .read(id: id, try named.place(of: file), maxBytes: largest)
    case .piece(let file, let bytes, let version):
      .piece(
        id: id, try named.place(of: file), from: bytes.lowerBound, maxBytes: Int64(bytes.count), of: version)
    }
  }
}

extension DeviceNamedFile {
  /// The Mac compares bytes, so this does too.
  fileprivate func place(of wanted: String) throws -> DeviceNamedFile {
    if wanted.utf8.elementsEqual(path.utf8) { return self }
    let start = path + "/"
    guard wanted.utf8.starts(with: start.utf8), wanted.utf8.count > start.utf8.count else {
      throw RemoteFileError(code: .permission, message: "Not in the place Claude names.")
    }
    var place = self
    place.below = String(Substring(wanted.utf8.dropFirst(start.utf8.count)))
    return place
  }
}

enum MacFilesProblem: LocalizedError, Equatable, Sendable {
  case refused(exitStatus: Int, reason: String)
  case unreadable
  case anotherProtocol
  case olderKage

  var errorDescription: String? {
    switch self {
    case .refused(_, let reason) where !reason.isEmpty: reason
    case .refused: "The Mac refused to show its files."
    case .unreadable: "The Mac's answer couldn't be read."
    case .anotherProtocol: "This Mac's Kage and this app don't match. Update both."
    case .olderKage: "Update Kage on this Mac to see this."
    }
  }
}
