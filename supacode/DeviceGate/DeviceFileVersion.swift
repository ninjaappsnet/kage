import Darwin

/// Which file this is, and which state of it.
nonisolated struct DeviceFileVersion: Equatable, Sendable {
  let text: String

  init(_ info: stat) {
    let times = [info.st_birthtimespec, info.st_mtimespec, info.st_ctimespec].flatMap { [$0.tv_sec, $0.tv_nsec] }
    let numbers = [Int64(info.st_dev), Int64(bitPattern: info.st_ino), Int64(info.st_gen), Int64(info.st_size)]
    text = (numbers + times.map(Int64.init)).map(String.init).joined(separator: ".")
  }
}
