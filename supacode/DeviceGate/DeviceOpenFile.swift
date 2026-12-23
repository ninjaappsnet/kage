import Darwin
import Foundation

/// A file or folder that is open, with the place it really is at. What is checked is what is read: nothing here
/// opens it a second time by its name.
nonisolated final class DeviceOpenFile: Sendable {
  nonisolated enum Links { case followed, refused }

  let place: String
  private let descriptor: Int32

  /// With `links` refused a link anywhere in the path, also as its last part, opens nothing.
  init(_ path: String, in folder: DeviceOpenFile? = nil, links: Links = .followed) throws(RemoteFileError) {
    let refusal = links == .refused ? O_NOFOLLOW_ANY : 0
    descriptor = openat(folder?.descriptor ?? AT_FDCWD, path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | refusal)
    guard descriptor >= 0 else { throw .posix(errno, path: path) }
    var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
    guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else {
      let failure = errno
      close(descriptor)
      throw .posix(failure, path: path)
    }
    place = buffer.withUnsafeBufferPointer { $0.baseAddress.map { String(cString: $0) } ?? "" }
  }

  deinit { if descriptor >= 0 { close(descriptor) } }

  static func realPlace(_ path: String) -> String? { realPlace(path, links: .followed) }

  static func realPlace(_ path: String, links: Links) -> String? { (try? DeviceOpenFile(path, links: links))?.place }

  static func isLink(_ path: String, in folder: DeviceOpenFile? = nil) -> Bool {
    var info = Darwin.stat()
    return fstatat(folder?.descriptor ?? AT_FDCWD, path, &info, AT_SYMLINK_NOFOLLOW) == 0
      && info.st_mode & S_IFMT == S_IFLNK
  }

  /// Where something that can't be opened would be: below the real place of the nearest folder that can.
  static func wouldBePlace(_ path: String) -> String {
    var names = DevicePlace.names(in: path)
    var missing: [String] = []
    while let name = names.popLast() {
      missing.insert(name, at: 0)
      if let folder = realPlace("/" + names.joined(separator: "/")) {
        return (folder == "/" ? "" : folder) + "/" + missing.joined(separator: "/")
      }
    }
    return "/"
  }

  static func contains(_ place: String, in folder: String) -> Bool {
    place.utf8.elementsEqual(folder.utf8) || place.utf8.starts(with: (folder + "/").utf8)
  }

  func stat() throws(RemoteFileError) -> RemoteFileStatResult {
    let info = try info()
    return RemoteFileStatResult(
      kind: RemoteFilePOSIX.kind(of: info.st_mode), size: Int64(info.st_size),
      mtime: RemoteFilePOSIX.milliseconds(info.st_mtimespec))
  }

  /// Differs as soon as the file is written, cut, or another one is in its place, also when its times were put back.
  func version() throws(RemoteFileError) -> DeviceFileVersion { DeviceFileVersion(try info()) }

  func isFileOrFolder() throws(RemoteFileError) -> Bool {
    [S_IFREG, S_IFDIR].contains(try info().st_mode & S_IFMT)
  }

  func hasSecondName() throws(RemoteFileError) -> Bool { try info().st_nlink > 1 }

  func head(_ length: Int) -> Data {
    var data = Data(count: length)
    let count = data.withUnsafeMutableBytes { pread(descriptor, $0.baseAddress, $0.count, 0) }
    return data.prefix(max(0, count))
  }

  /// What `isShown` refuses keeps its name and nothing else. A link is judged by where it leads.
  func list(showHidden: Bool, isShown: (String) -> Bool) throws(RemoteFileError) -> RemoteFileListResult {
    let copy = fcntl(descriptor, F_DUPFD_CLOEXEC, 0)
    guard copy >= 0 else { throw .posix(errno, path: place) }
    guard let directory = fdopendir(copy) else {
      let failure = errno
      close(copy)
      throw .posix(failure, path: place)
    }
    defer { closedir(directory) }
    let entries = RemoteFileRequestHandler.entries(of: directory, showHidden: showHidden)
    return RemoteFileListResult(
      entries: entries.map { entry in
        let leadsTo = entry.kind == .symlink ? (try? DeviceOpenFile(entry.name, in: self))?.place : child(entry.name)
        if let leadsTo, isShown(leadsTo) { return entry }
        return RemoteFileListResult.Entry(name: entry.name, kind: entry.kind, size: 0, mtime: 0, targetKind: nil)
      })
  }

  func read(maxBytes: Int64) throws(RemoteFileError) -> RemoteFileReadResult {
    let info = try info()
    guard RemoteFilePOSIX.kind(of: info.st_mode) == .file else {
      throw RemoteFileError(code: .badRequest, message: "Not a file: \(place)")
    }
    let size = Int64(info.st_size)
    guard size <= maxBytes else { throw .tooLarge(size: size, maxBytes: maxBytes) }
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 1 << 16)
    while true {
      let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
      if count < 0 {
        if errno == EINTR { continue }
        throw .posix(errno, path: place)
      }
      if count == 0 { break }
      data.append(contentsOf: chunk.prefix(count))
      if Int64(data.count) > maxBytes { throw .tooLarge(size: Int64(data.count), maxBytes: maxBytes) }
    }
    return RemoteFileReadResult(
      data: data, size: Int64(data.count), mtime: RemoteFilePOSIX.milliseconds(info.st_mtimespec))
  }

  /// Fewer bytes only where the file ends.
  func bytes(from offset: Int64, count: Int) throws(RemoteFileError) -> Data {
    var chunk = [UInt8](repeating: 0, count: count)
    var length = 0
    while length < count {
      let read = chunk.withUnsafeMutableBytes {
        pread(descriptor, $0.baseAddress?.advanced(by: length), count - length, off_t(offset) + off_t(length))
      }
      if read < 0, errno == EINTR { continue }
      guard read >= 0 else { throw .posix(errno, path: place) }
      if read == 0 { break }
      length += read
    }
    return Data(chunk.prefix(length))
  }

  private func child(_ name: String) -> String { (place == "/" ? "" : place) + "/" + name }

  private func info() throws(RemoteFileError) -> Darwin.stat {
    var info = Darwin.stat()
    guard fstat(descriptor, &info) == 0 else { throw .posix(errno, path: place) }
    return info
  }
}
