import Foundation

/// A path a message of Claude names: as Claude wrote it, and as an absolute path without "." and "..".
nonisolated struct ClaudeNamedPath: Codable, Equatable, Hashable, Sendable {
  var text: String
  var path: String
}

nonisolated extension ClaudeConversation {
  static let mostNames = 50
  static let longestNamedPath = 4096

  private static let pathKeys = [
    "Write": "file_path", "Edit": "file_path", "MultiEdit": "file_path", "NotebookEdit": "notebook_path",
  ]

  /// What the entries of one row name, by entry id. It depends on the row and the home folder alone, so what the
  /// chat is told and what a request may open can't differ.
  static func names(in row: Data, at offset: Int64, home: String) -> [String: [ClaudeNamedPath]] {
    let shown = entries(of: row, at: offset).filter(\.canName)
    guard !shown.isEmpty, let json = ClaudeJSON.object(row) else { return [:] }
    let base = ClaudeNamedPath.Base(folder: json["cwd"] as? String, home: home)
    let blocks = (json["message"] as? [String: Any])?["content"] as? [Any] ?? []
    return shown.reduce(into: [:]) { names, entry in
      let found = Self.names(in: entry, blocks, base)
      if !found.isEmpty { names[entry.id] = found }
    }
  }

  static func names(of found: Found, home: String) -> [ClaudeNamedPath] {
    names(in: found.row, at: found.place.offset, home: home)[entryID(found.place.offset, found.place.block)] ?? []
  }

  private static func names(
    in entry: DeviceChatEntry, _ blocks: [Any], _ base: ClaudeNamedPath.Base
  ) -> [ClaudeNamedPath] {
    switch entry.kind {
    case .assistant(let text): return ClaudeTextPaths.names(in: text, isCut: entry.isCut, base)
    case .step(_, let tool, _):
      guard let key = pathKeys[tool], let index = Place(entry.id)?.block, blocks.indices.contains(index),
        let input = (blocks[index] as? [String: Any])?["input"] as? [String: Any], let path = input[key] as? String
      else { return [] }
      return [ClaudeNamedPath(path, base)].compactMap { $0 }
    case .user, .result, .compacted, .problem, .notShown: return []
    }
  }
}

nonisolated extension DeviceChatEntry {
  fileprivate var canName: Bool {
    switch kind {
    case .assistant, .step: true
    case .user, .result, .compacted, .problem, .notShown: false
    }
  }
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
    for name in DevicePlace.names(in: whole) where name != "." {
      guard name != "..." else { return nil }
      if name == ".." { _ = names.popLast() } else { names.append(name) }
    }
    let path = "/" + names.joined(separator: "/")
    guard names.count > 1, path.utf8.count <= ClaudeConversation.longestNamedPath else { return nil }
    self.init(text: text, path: path)
  }

  /// Control characters, and those that turn the direction of the text around them.
  static func isNeverInAPath(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.generalCategory == .control || (0x202A...0x202E).contains(scalar.value)
      || (0x2066...0x2069).contains(scalar.value)
  }
}
