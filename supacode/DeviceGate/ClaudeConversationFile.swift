import Darwin
import Foundation

/// One open conversation file. It is only ever read.
nonisolated final class ClaudeConversationFile: Sendable {
  nonisolated struct Identity: Hashable, Sendable {
    var inode: UInt64
    var born: Int64
  }

  nonisolated struct Stamp: Equatable, Sendable {
    var size: Int64
    var modified: Int64
  }

  let identity: Identity
  private let descriptor: Int32

  /// Takes the descriptor over, also when this fails.
  init?(descriptor: Int32) {
    var info = stat()
    guard descriptor >= 0, fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
      if descriptor >= 0 { close(descriptor) }
      return nil
    }
    identity = Identity(inode: info.st_ino, born: Self.nanoseconds(info.st_birthtimespec))
    self.descriptor = descriptor
  }

  deinit { close(descriptor) }

  var stamp: Stamp? {
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { return nil }
    return Stamp(size: info.st_size, modified: Self.nanoseconds(info.st_mtimespec))
  }

  func read(_ range: Range<Int64>) -> Data {
    var data = Data(count: Int(range.upperBound - range.lowerBound))
    var filled = 0
    while filled < data.count {
      let (start, count) = (filled, data.count - filled)
      let got = data.withUnsafeMutableBytes {
        pread(descriptor, $0.baseAddress?.advanced(by: start), count, range.lowerBound + Int64(start))
      }
      if got < 0, errno == EINTR { continue }
      guard got > 0 else { break }
      filled += got
    }
    return data.prefix(filled)
  }

  private static func nanoseconds(_ time: timespec) -> Int64 {
    Int64(time.tv_sec) * 1_000_000_000 + Int64(time.tv_nsec)
  }
}
