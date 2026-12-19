import Darwin
import Foundation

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
  private let beforeEachCall: @Sendable () -> Void

  init?(descriptor: Int32, beforeEachCall: @escaping @Sendable () -> Void = {}) {
    var info = stat()
    guard descriptor >= 0, fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
      if descriptor >= 0 { close(descriptor) }
      return nil
    }
    identity = Identity(inode: info.st_ino, born: Self.nanoseconds(info.st_birthtimespec))
    self.descriptor = descriptor
    self.beforeEachCall = beforeEachCall
  }

  deinit { close(descriptor) }

  var stamp: Stamp? {
    beforeEachCall()
    var info = stat()
    guard fstat(descriptor, &info) == 0 else { return nil }
    return Stamp(size: info.st_size, modified: Self.nanoseconds(info.st_mtimespec))
  }

  func read(_ range: Range<Int64>) -> Data {
    var data = Data(count: Int(range.upperBound - range.lowerBound))
    var filled = 0
    while filled < data.count {
      let (start, count) = (filled, data.count - filled)
      beforeEachCall()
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
