import Foundation

/// How a file's path is written into a message, so that ``ClaudeTextPaths`` finds exactly this path in it.
nonisolated enum DevicePathInText {
  /// As it is, or else as inline code. Nil when neither reads back.
  static func written(_ path: String) -> String? {
    [path, "`\(path)`"].first { spelling in
      ["", " ", " and more"].allSatisfy { adds(spelling + $0, path, to: "") }
    }
  }

  /// What goes in where the cursor is: apart from what no path can follow, and with a space behind it.
  static func inserted(_ path: String, after text: String) -> String? {
    guard let written = written(path) else { return nil }
    let isApart = adds("/a/b ", "/a/b", to: text) && adds(written + " ", path, to: text)
    return (isApart ? "" : " ") + written + " "
  }

  private static func adds(_ spelling: String, _ path: String, to text: String) -> Bool {
    paths(in: text + spelling) == paths(in: text).union([Array(path.utf8)])
  }

  /// By their bytes, because a String equals one that spells an accent in another way.
  private static func paths(in text: String) -> Set<[UInt8]> {
    Set(ClaudeTextPaths.names(in: text, isCut: false, anyHome).map { Array($0.path.utf8) })
  }

  /// Never "/", which would make "~/tmp/a" read as "/tmp/a".
  private static let anyHome = ClaudeNamedPath.Base(folder: nil, home: "/~")
}
