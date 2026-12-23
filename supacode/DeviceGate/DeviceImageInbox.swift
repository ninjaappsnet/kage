import Darwin
import Foundation

nonisolated struct DeviceImageInbox: Sendable {
  static let largestImage = 25 << 20
  static let retention: TimeInterval = 7 * 24 * 60 * 60

  nonisolated enum Problem: Error, Equatable, Sendable {
    case folder
    case unreadable
    case unwritable
  }

  var base = "/tmp"
  var longestSilence = Duration.seconds(60)

  var folder: String { base + "/kage-" + NSUserName() }

  func save(_ format: DeviceImageFormat, from input: FileHandle) throws -> String {
    let data = try image(arrivingOn: input.fileDescriptor)
    guard Self.isImage(data, format) else { throw DeviceGateRefusal.notAnImage }
    try prepareFolder()
    let path = folder + "/device-" + UUID().uuidString.lowercased() + "." + format.rawValue
    let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard descriptor >= 0 else { throw Problem.unwritable }
    do {
      try FileHandle(fileDescriptor: descriptor, closeOnDealloc: true).write(contentsOf: data)
    } catch {
      unlink(path)
      throw Problem.unwritable
    }
    return path
  }

  private func image(arrivingOn descriptor: Int32) throws -> Data {
    var data = Data()
    while true {
      let chunk = try nextBytes(on: descriptor)
      guard !chunk.isEmpty else { return data }
      data.append(chunk)
      guard data.count <= Self.largestImage else { throw DeviceGateRefusal.imageTooLarge }
    }
  }

  private func nextBytes(on descriptor: Int32) throws -> Data {
    let deadline = ContinuousClock.now + longestSilence
    var arrival = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
    var ready: Int32
    repeat {
      let rest = max(0, ContinuousClock.now.duration(to: deadline) / .milliseconds(1))
      ready = poll(&arrival, 1, Int32(rest.rounded(.up)))
    } while ready < 0 && errno == EINTR
    guard ready != 0 else { throw DeviceGateRefusal.imageStoppedArriving }
    guard ready > 0 else { throw Problem.unreadable }
    var bytes = [UInt8](repeating: 0, count: 1 << 16)
    let count = read(descriptor, &bytes, bytes.count)
    guard count >= 0 else { throw Problem.unreadable }
    return Data(bytes.prefix(count))
  }

  static func isImage(_ data: Data, _ format: DeviceImageFormat) -> Bool {
    let bytes = [UInt8](data.prefix(16))
    func text(_ range: Range<Int>) -> String {
      bytes.count >= range.upperBound ? String(bytes: bytes[range], encoding: .isoLatin1) ?? "" : ""
    }
    switch format {
    case .png: return bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    case .jpg: return bytes.starts(with: [0xFF, 0xD8, 0xFF])
    case .gif: return ["GIF87a", "GIF89a"].contains(text(0..<6))
    case .webp: return text(0..<4) == "RIFF" && text(8..<12) == "WEBP"
    case .heic: return text(4..<8) == "ftyp" && ["heic", "heix", "hevc", "mif1", "msf1"].contains(text(8..<12))
    }
  }

  private func prepareFolder() throws {
    mkdir(folder, 0o700)
    var info = stat()
    guard lstat(folder, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(),
      chmod(folder, 0o700) == 0
    else { throw Problem.folder }
    let oldest = Date().addingTimeInterval(-Self.retention)
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
      let path = folder + "/" + name
      let attributes = try? FileManager.default.attributesOfItem(atPath: path)
      guard attributes?[.type] as? FileAttributeType == .typeRegular,
        let changed = attributes?[.modificationDate] as? Date, changed < oldest
      else { continue }
      unlink(path)
    }
  }
}
