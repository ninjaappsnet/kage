import Darwin
import Foundation

/// Where macOS asks the person before a program opens something, told by `lstat` and `readlink` alone. A walk ends at
/// the first guarded name, so nothing at or below it is touched.
nonisolated struct MacGuardedPlaces: Sendable {
  nonisolated enum Look: Equatable, Sendable {
    case folder(disk: dev_t)
    case file(disk: dev_t)
    case link
    case missing
    case unknown
  }

  nonisolated struct Calls: Sendable {
    var look: @Sendable (String) -> Look
    var target: @Sendable (String) -> String?
    /// The account's home as the user record names it, never `HOME`.
    var home: @Sendable () -> String?
    var users = "/Users"
  }

  private static let guardedFolders: Set = [
    "desktop", "documents", "downloads", "library", "movies", "music", "pictures",
  ]
  private static let mostLinks = 32

  let home: String
  private let homeDisk: dev_t
  private let calls: Calls

  /// Nil on a Mac whose home isn't a plain folder directly in /Users: Kage can't know there what macOS guards.
  init?(calls: Calls = .live) {
    guard let users = DevicePlace(calls.users), let place = calls.home().flatMap(DevicePlace.init),
      place.isAtOrBelow(users), place.names.count == users.names.count + 1
    else { return nil }
    home = "/" + place.names.joined(separator: "/")
    guard case .folder(let disk) = calls.look(home), case .folder = calls.look(calls.users) else { return nil }
    (homeDisk, self.calls) = (disk, calls)
  }

  /// The real place of a path, also of one where nothing is yet. Nil where macOS may ask, and where that can't be told.
  func place(of path: String) -> String? {
    guard path.utf8.first == UInt8(ascii: "/"), !path.utf8.contains(0) else { return nil }
    var walked: [Part] = []
    var ahead = DevicePlace.names(in: path)[...]
    var links = 0
    while let name = ahead.popFirst() {
      switch step(to: name, from: walked) {
      case .walked(let parts): walked = parts
      case .link(let target):
        links += 1
        guard links <= Self.mostLinks else { return nil }
        if target.utf8.first == UInt8(ascii: "/") { walked = [] }
        ahead = (DevicePlace.names(in: target) + ahead)[...]
      case nil: return nil
      }
    }
    guard walked.isEmpty || walked.last?.disk == homeDisk else { return nil }
    return Self.path(walked.map(\.name))
  }

  private nonisolated struct Part {
    var name: String
    var disk: dev_t
    /// Something can be below it.
    var isFolder: Bool
  }

  private nonisolated enum Step {
    case walked([Part])
    case link(String)
  }

  private func step(to name: String, from walked: [Part]) -> Step? {
    if name == "." { return .walked(walked) }
    if name == ".." { return walked.last?.isFolder == false ? nil : .walked(walked.dropLast()) }
    let names = walked.map(\.name) + [name]
    guard names[0].utf8.first != UInt8(ascii: "."), !isGuarded(names) else { return nil }
    if let last = walked.last, !last.isFolder {
      return .walked(walked + [Part(name: name, disk: last.disk, isFolder: false)])
    }
    let path = Self.path(names)
    switch calls.look(path) {
    case .folder(let disk):
      guard disk == homeDisk || disk == calls.look("/").disk else { return nil }
      return .walked(walked + [Part(name: name, disk: disk, isFolder: true)])
    case .file(let disk): return .walked(walked + [Part(name: name, disk: disk, isFolder: false)])
    case .missing:
      return walked.last.map { .walked(walked + [Part(name: name, disk: $0.disk, isFolder: false)]) }
    case .link: return calls.target(path).flatMap { $0.isEmpty ? nil : .link($0) }
    case .unknown: return nil
    }
  }

  private func isGuarded(_ names: [String]) -> Bool {
    guard let users = DevicePlace(calls.users), let place = DevicePlace(Self.path(names)) else { return true }
    let below = place.folded.dropFirst(users.folded.count)
    return place.isAtOrBelow(users) && below.count > 1 && Self.guardedFolders.contains(below[below.startIndex + 1])
  }

  private static func path(_ names: [String]) -> String { "/" + names.joined(separator: "/") }
}

nonisolated extension MacGuardedPlaces.Look {
  var disk: dev_t? {
    switch self {
    case .folder(let disk), .file(let disk): disk
    case .link, .missing, .unknown: nil
    }
  }
}

nonisolated extension MacGuardedPlaces.Calls {
  static let live = Self(
    look: { path in
      var info = Darwin.stat()
      guard lstat(path, &info) == 0 else { return [ENOENT, ENOTDIR].contains(errno) ? .missing : .unknown }
      return switch info.st_mode & S_IFMT {
      case S_IFLNK: .link
      case S_IFDIR: .folder(disk: info.st_dev)
      default: .file(disk: info.st_dev)
      }
    },
    target: { path in
      var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
      let count = readlink(path, &buffer, buffer.count)
      guard count > 0, count < buffer.count else { return nil }
      return String(validating: buffer.prefix(count), as: UTF8.self)
    },
    home: homeInTheUserRecord)

  @Sendable private static func homeInTheUserRecord() -> String? {
    var text = [CChar](repeating: 0, count: 1 << 14)
    return text.withUnsafeMutableBufferPointer { text in
      var entry = passwd()
      var found: UnsafeMutablePointer<passwd>?
      guard getpwuid_r(getuid(), &entry, text.baseAddress, text.count, &found) == 0, found != nil else { return nil }
      return entry.pw_dir.flatMap { String(validatingCString: $0) }
    }
  }
}
