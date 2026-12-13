import Foundation

/// A Mac's project files as its gate shows them to a paired device: they can be looked at, never changed.
struct MacFiles: Sendable {
  var list: @Sendable (_ folder: String, _ showsHidden: Bool) async throws -> [RemoteFileListResult.Entry]
  var stat: @Sendable (_ path: String) async throws -> RemoteFileStatResult
  var read: @Sendable (_ file: String, _ largest: Int64) async throws -> RemoteFileReadResult
}

enum MacFilesRequest: Equatable, Sendable {
  case hello
  case list(folder: String, showsHidden: Bool)
  case stat(path: String)
  case read(file: String, largest: Int64)

  func line(id: Int) throws -> Data {
    let request: RemoteFileRequest =
      switch self {
      case .hello: .hello(id: id)
      case .list(let folder, let showsHidden): .list(id: id, path: folder, showHidden: showsHidden)
      case .stat(let path): .stat(id: id, path: path)
      case .read(let file, let largest): .read(id: id, path: file, maxBytes: largest)
      }
    return try RemoteFileWire.encodeLine(request) + Data([MacFilesChannel.lineEnd])
  }
}

enum MacFilesProblem: LocalizedError, Equatable, Sendable {
  case refused(exitStatus: Int, reason: String)
  case unreadable
  case anotherProtocol

  var errorDescription: String? {
    switch self {
    case .refused(_, let reason) where !reason.isEmpty: reason
    case .refused: "The Mac refused to show its files."
    case .unreadable: "The Mac's answer couldn't be read."
    case .anotherProtocol: "This Mac's Kage and this app don't match. Update both."
    }
  }
}
