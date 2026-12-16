import Darwin
import Foundation

nonisolated struct DeviceGateFiles: Sendable {
  static let largestFile: Int64 = 20 << 20

  var handler: RemoteFileRequestHandler
  private let roots: [String]

  init(projectRoots: [String], homes: [String], handler: RemoteFileRequestHandler) {
    self.handler = handler
    let homePaths = homes.map { Self.canonicalPath($0) ?? $0 }
    roots = projectRoots.compactMap(Self.canonicalPath).filter { root in
      root != "/" && !homePaths.contains { Self.contains($0, in: root) }
    }
  }

  struct Answer: Sendable {
    var line: Data
    var isAllowed: Bool
  }

  func answer(_ request: RemoteFileRequest) -> Answer {
    do throws(RemoteFileError) {
      switch request.operation {
      case .hello:
        return Answer(line: RemoteFileRequestHandler.success(request.id, handler.hello()), isAllowed: true)
      case .list:
        let file = try confined(request.path)
        defer { close(file.descriptor) }
        return success(request.id, try list(file.path, showHidden: request.showHidden ?? false))
      case .stat:
        let file = try confined(request.path)
        defer { close(file.descriptor) }
        return success(request.id, try handler.stat(path: file.path))
      case .read:
        let file = try confined(request.path)
        defer { close(file.descriptor) }
        return success(request.id, try read(file, maxBytes: min(request.maxBytes ?? 0, Self.largestFile)))
      case .write, .watch, .gitStatus:
        throw Self.notAllowed
      }
    } catch {
      return Answer(
        line: RemoteFileRequestHandler.failure(request.id, error),
        isAllowed: error != Self.notAllowed && error != Self.outside)
    }
  }

  static let notAllowed = RemoteFileError(code: .permission, message: "A paired device can't do that.")
  static let outside = RemoteFileError(code: .permission, message: "Not inside one of this Mac's projects.")

  private struct OpenFile {
    var descriptor: Int32
    var path: String
  }

  private func success<Value: Codable & Sendable>(_ id: Int, _ value: Value) -> Answer {
    Answer(line: RemoteFileRequestHandler.success(id, value), isAllowed: true)
  }

  private func confined(_ path: String?) throws(RemoteFileError) -> OpenFile {
    guard let path, path.hasPrefix("/"), !path.utf8.contains(0) else { throw Self.outside }
    let descriptor = Self.open(path)
    let failure = errno
    guard descriptor >= 0, let real = Self.path(of: descriptor) else {
      if descriptor >= 0 { close(descriptor) }
      let parent = (path as NSString).deletingLastPathComponent
      guard let parentPath = Self.canonicalPath(parent), isInsideProject(parentPath) else { throw Self.outside }
      throw .posix(failure, path: path)
    }
    guard isInsideProject(real) else {
      close(descriptor)
      throw Self.outside
    }
    return OpenFile(descriptor: descriptor, path: real)
  }

  private func list(_ path: String, showHidden: Bool) throws(RemoteFileError) -> RemoteFileListResult {
    var result = try handler.list(path: path, showHidden: showHidden)
    result.entries = result.entries.map { entry in
      guard entry.kind == .symlink else { return entry }
      if let target = Self.canonicalPath(path + "/" + entry.name), isInsideProject(target) { return entry }
      return RemoteFileListResult.Entry(name: entry.name, kind: .symlink, size: 0, mtime: 0, targetKind: nil)
    }
    return result
  }

  private func read(_ file: OpenFile, maxBytes: Int64) throws(RemoteFileError) -> RemoteFileReadResult {
    var info = Darwin.stat()
    guard fstat(file.descriptor, &info) == 0 else { throw .posix(errno, path: file.path) }
    guard RemoteFilePOSIX.kind(of: info.st_mode) == .file else {
      throw RemoteFileError(code: .badRequest, message: "Not a file: \(file.path)")
    }
    let size = Int64(info.st_size)
    guard size <= maxBytes else { throw .tooLarge(size: size, maxBytes: maxBytes) }
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 1 << 16)
    while true {
      let count = chunk.withUnsafeMutableBytes { Darwin.read(file.descriptor, $0.baseAddress, $0.count) }
      if count < 0 {
        if errno == EINTR { continue }
        throw .posix(errno, path: file.path)
      }
      if count == 0 { break }
      data.append(contentsOf: chunk.prefix(count))
      if Int64(data.count) > maxBytes { throw .tooLarge(size: Int64(data.count), maxBytes: maxBytes) }
    }
    return RemoteFileReadResult(
      data: data, size: Int64(data.count), mtime: RemoteFilePOSIX.milliseconds(info.st_mtimespec))
  }

  private func isInsideProject(_ path: String) -> Bool {
    roots.contains { Self.contains(path, in: $0) }
  }

  private static func contains(_ path: String, in root: String) -> Bool {
    path == root || path.hasPrefix(root + "/")
  }

  private static func open(_ path: String) -> Int32 {
    Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
  }

  private static func path(of descriptor: Int32) -> String? {
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return nil }
    return buffer.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } }
  }

  static func canonicalPath(_ path: String) -> String? {
    let descriptor = open(path)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    return Self.path(of: descriptor)
  }
}
