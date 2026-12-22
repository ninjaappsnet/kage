import Foundation

nonisolated extension ClaudeConversation {
  static let mostNames = 50
  static let longestNamedPath = 4096
}

nonisolated extension ClaudeNamedPath {
  nonisolated struct Base: Equatable, Sendable {
    var folder: String?
    var home: String
  }

  /// Nil for what is no usable path, and for what lies directly in "/", which never opens.
  init?(_ text: String, _ base: Base) {
    guard !text.isEmpty, text != "~/", !text.unicodeScalars.contains(where: Self.isNeverInAPath) else { return nil }
    let whole: String
    if text.utf8.first == UInt8(ascii: "/") {
      whole = text
    } else if text.utf8.starts(with: "~/".utf8) {
      whole = base.home + "/" + String(text.unicodeScalars.dropFirst(2))
    } else if let folder = base.folder {
      whole = folder + "/" + text
    } else {
      return nil
    }
    guard whole.utf8.first == UInt8(ascii: "/") else { return nil }
    var names: [String] = []
    for name in Self.names(in: whole) where name != "." {
      guard name != "..." else { return nil }
      if name == ".." { _ = names.popLast() } else { names.append(name) }
    }
    let path = "/" + names.joined(separator: "/")
    guard names.count > 1, path.utf8.count <= ClaudeConversation.longestNamedPath else { return nil }
    self.init(text: text, path: path)
  }

  /// A slash followed by a combining accent is one Character, but still a slash to the file system.
  static func names(in path: String) -> [String] {
    path.utf8.split(separator: UInt8(ascii: "/")).map { String(Substring($0)) }
  }

  /// Control characters, and those that turn the direction of the text around them.
  static func isNeverInAPath(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.generalCategory == .control || (0x202A...0x202E).contains(scalar.value)
      || (0x2066...0x2069).contains(scalar.value)
  }
}
