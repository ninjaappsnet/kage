import Foundation

/// What zmx holds for a program that isn't reading, as its own source says it.
enum InputZmxHolds {
  struct Unsaid: Error {}

  static func size() throws -> Int {
    let source = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "ThirdParty/zmx/src/loop.zig")
    return try size(in: String(contentsOf: source, encoding: .utf8))
  }

  static func size(in source: String) throws -> Int {
    let lines = source.matches(of: /const PTY_WRITE_BUF_MAX = (\d+) \* (\d+);/)
    guard lines.count == 1, let line = lines.first, let count = Int(line.1), let unit = Int(line.2) else {
      throw Unsaid()
    }
    return count * unit
  }
}
