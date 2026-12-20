import Darwin
import Foundation

/// Each channel is a process of its own, and a file lock ends with the process that holds it. The file also keeps the
/// mark each session was typed last.
nonisolated final class DeviceSayTurn {
  private static let mostMarks: off_t = 1 << 20

  private let path: String
  private let place: off_t
  private var descriptor: Int32 = -1

  init(_ session: String, in folder: URL) {
    path = folder.appending(path: "say.lock").path(percentEncoded: false)
    place = off_t(session.filter(\.isHexDigit).suffix(15), radix: 16) ?? 0
  }

  deinit { end() }

  func begin(by deadline: ContinuousClock.Instant, whileWaiting: () -> Void) throws -> Bool {
    descriptor = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw DeviceGateRefusal.failed }
    while true {
      var lock = Darwin.flock(l_start: place, l_len: 1, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
      if fcntl(descriptor, F_SETLK, &lock) == 0 { return true }
      guard errno == EAGAIN || errno == EACCES || errno == EINTR else { throw DeviceGateRefusal.failed }
      guard .now < deadline else {
        end()
        return false
      }
      whileWaiting()
    }
  }

  /// nil when none was typed yet.
  var lastMark: Result<Unicode.Scalar?, DeviceSayObstacle> {
    var byte: UInt8 = 0
    let count = pread(descriptor, &byte, 1, place % Self.mostMarks)
    if count == 0 || count == 1 && byte == 0 { return .success(nil) }
    let mark = Unicode.Scalar(byte)
    return count == 1 && SayMarks.all.contains(mark) ? .success(mark) : .failure(.markUnknown)
  }

  func keep(_ mark: Unicode.Scalar?) -> Bool {
    var byte = mark.map { UInt8(ascii: $0) } ?? 0
    return pwrite(descriptor, &byte, 1, place % Self.mostMarks) == 1
  }

  func end() {
    if descriptor >= 0 { close(descriptor) }
    descriptor = -1
  }
}
