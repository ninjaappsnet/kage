import Foundation

nonisolated extension ClaudeConversation {
  private static let pathKeys = [
    "Write": "file_path", "Edit": "file_path", "MultiEdit": "file_path", "NotebookEdit": "notebook_path",
  ]

  /// The entries of one row, each with what it names. That depends on the row and the home folder alone, so what the
  /// chat is told and what a request may open can't differ.
  static func entries(of row: Data, at offset: Int64, home: String) -> [DeviceChatEntry] {
    let entries = entries(of: row, at: offset)
    guard entries.contains(where: \.canName), let json = ClaudeJSON.object(row) else { return entries }
    let base = ClaudeNamedPath.Base(folder: json["cwd"] as? String, home: home)
    let blocks = (json["message"] as? [String: Any])?["content"] as? [Any] ?? []
    return entries.map { entry in
      let found = names(in: entry, blocks, base)
      var entry = entry
      entry.names = found.isEmpty ? nil : found
      return entry
    }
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
