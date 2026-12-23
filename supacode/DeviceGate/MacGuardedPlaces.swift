import Darwin
import Foundation

/// Where macOS asks the person before a program opens something, told by `lstat` and `readlink` alone. A walk ends at
/// the first guarded name, so nothing at or below it is touched.
nonisolated struct MacGuardedPlaces: Sendable {
  nonisolated enum Look: Equatable, Sendable {
    case there(disk: dev_t, isLink: Bool)
    case missing
    case unknown
  }

  nonisolated struct Calls: Sendable {
    var look: @Sendable (String) -> Look
    var target: @Sendable (String) -> String?
  }

  private static let guardedFolders: Set = [
    "desktop", "documents", "downloads", "library", "movies", "music", "pictures",
  ]
  private static let mostLinks = 32

  /// The homes by their real places, nil when one of them can't be told.
  let homes: [String]?
  private let calls: Calls
  private var homePlaces: [DevicePlace]
  private var disks: Set<dev_t> = []

  init(homes: [String], accountHome: String? = NSHomeDirectoryForUser(NSUserName()), calls: Calls = .live) {
    self.calls = calls
    homePlaces = (homes + [accountHome].compactMap(\.self)).compactMap(DevicePlace.init)
    var walk = Walk(calls: calls, homes: homePlaces, disks: nil)
    let real = homes.compactMap { walk.place(of: $0) }
    self.homes = real.count == homes.count ? real : nil
    homePlaces += real.compactMap(DevicePlace.init)
    disks = Set(real.compactMap { calls.look($0).disk })
  }

  /// The real place of a path, also of one where nothing is yet. Nil where macOS may ask, and where that can't be told.
  func place(of path: String) -> String? {
    guard homes != nil else { return nil }
    var walk = Walk(calls: calls, homes: homePlaces, disks: disks)
    return walk.place(of: path)
  }

  private struct Walk {
    let calls: Calls
    let homes: [DevicePlace]
    /// Nil lets every disk through.
    let disks: Set<dev_t>?

    private var real: [String] = []
    private var disk: dev_t?
    private var isMissing = false

    init(calls: Calls, homes: [DevicePlace], disks: Set<dev_t>?) {
      (self.calls, self.homes, self.disks) = (calls, homes, disks)
    }

    mutating func place(of path: String) -> String? {
      guard path.utf8.first == UInt8(ascii: "/"), !path.utf8.contains(0) else { return nil }
      (real, disk, isMissing) = ([], nil, false)
      var ahead = DevicePlace.names(in: path)[...]
      var links = 0
      while let name = ahead.popFirst() {
        guard let target = step(to: name) else { return nil }
        guard !target.isEmpty else { continue }
        links += 1
        guard links <= MacGuardedPlaces.mostLinks else { return nil }
        if target.utf8.first == UInt8(ascii: "/") { real = [] }
        ahead = (DevicePlace.names(in: target) + ahead)[...]
      }
      guard real.isEmpty || isOnAHomesDisk else { return nil }
      return "/" + real.joined(separator: "/")
    }

    private var isOnAHomesDisk: Bool { disks.map { disks in disk.map(disks.contains) ?? false } ?? true }

    /// Where a link leads, empty when the name is none. Nil ends the walk.
    private mutating func step(to name: String) -> String? {
      if name == "." { return "" }
      if name == ".." {
        guard !isMissing else { return nil }
        real = Array(real.dropLast())
        return ""
      }
      let next = real + [name]
      guard next[0].utf8.first != UInt8(ascii: "."), !isGuarded(next) else { return nil }
      if !isMissing {
        let path = "/" + next.joined(separator: "/")
        switch calls.look(path) {
        case .unknown: return nil
        case .missing: isMissing = true
        case .there(_, isLink: true): return calls.target(path).flatMap { $0.isEmpty ? nil : $0 }
        case .there(let found, isLink: false):
          guard isAllowed(found) else { return nil }
          disk = found
        }
      }
      real = next
      return ""
    }

    private func isAllowed(_ found: dev_t) -> Bool {
      guard let disks, !disks.contains(found) else { return true }
      return calls.look("/").disk == found
    }

    private func isGuarded(_ names: [String]) -> Bool {
      guard let place = DevicePlace("/" + names.joined(separator: "/")) else { return true }
      let isInUsers = place.folded.count > 2 && place.folded[0] == "users"
      return isInUsers && MacGuardedPlaces.guardedFolders.contains(place.folded[2])
        || homes.contains { home in
          place.isAtOrBelow(home)
            && place.folded.dropFirst(home.folded.count).first.map(MacGuardedPlaces.guardedFolders.contains) == true
        }
    }
  }
}

nonisolated extension MacGuardedPlaces.Look {
  var disk: dev_t? {
    if case .there(let disk, _) = self { disk } else { nil }
  }
}

nonisolated extension MacGuardedPlaces.Calls {
  static let live = Self(
    look: { path in
      var info = Darwin.stat()
      guard lstat(path, &info) == 0 else { return [ENOENT, ENOTDIR].contains(errno) ? .missing : .unknown }
      return .there(disk: info.st_dev, isLink: info.st_mode & S_IFMT == S_IFLNK)
    },
    target: { path in
      var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
      let count = readlink(path, &buffer, buffer.count)
      guard count > 0, count < buffer.count else { return nil }
      return String(validating: buffer.prefix(count), as: UTF8.self)
    })
}
