import Foundation

nonisolated extension ClaudeConversation {
  nonisolated struct Place: Equatable, Sendable {
    var offset: Int64
    var block: Int

    init?(_ entryID: String) {
      let parts = entryID.split(separator: ".", omittingEmptySubsequences: false)
      guard parts.count == 2, let offset = Int64(parts[0]), let block = Int(parts[1]), offset >= 0, block >= 0,
        ClaudeConversation.entryID(offset, block) == entryID
      else { return nil }
      self.offset = offset
      self.block = block
    }
  }

  nonisolated struct Found: Sendable {
    var row: Data
    var place: Place
  }

  /// Nil unless both rows show exactly this tool step, so that no other text of the file can be asked for.
  static func details(
    of toolUseID: String, step: Found, result: Found?, in conversation: String
  ) -> DeviceChatDetails? {
    guard let stepBlock = shownBlock(step, where: { $0.isStep(toolUseID) }) else { return nil }
    var resultBlock: ShownBlock?
    if let result {
      guard let found = shownBlock(result, where: { $0.isShownResult(toolUseID) }) else { return nil }
      resultBlock = found
    }
    let values = stepBlock.block["input"] as? [String: Any] ?? [:]
    let patch = (resultBlock?.row["toolUseResult"] as? [String: Any])?["structuredPatch"] as? [Any]
    let input = cut(readable(stepBlock.block["input"], values), to: longestText)
    let output = resultBlock.map { cut(text($0.block["content"]), to: longestText) }
    let diff = (patch.flatMap(ClaudeDiff.lines) ?? ClaudeDiff.lines(tool: stepBlock.block["name"], values))
      .map { ClaudeDiff.cut($0, to: longestText) }
    let path = ["file_path", "notebook_path"].lazy.compactMap { values[$0] as? String }.first
    return DeviceChatDetails(
      conversation: conversation, toolUseID: toolUseID, path: path.map { cut($0, to: longestPath).text },
      input: input.text, diff: diff?.lines, output: output?.text,
      isCut: input.isCut || output?.isCut == true || diff?.isCut == true)
  }

  private static let longestPath = 4096

  private struct ShownBlock {
    var row: [String: Any]
    var block: [String: Any]
  }

  private static func shownBlock(_ found: Found, where isWanted: (DeviceChatEntry.Kind) -> Bool) -> ShownBlock? {
    let id = entryID(found.place.offset, found.place.block)
    guard let entry = row(found.row, at: found.place.offset).entries.first(where: { $0.id == id }),
      isWanted(entry.kind), let json = ClaudeJSON.object(found.row),
      let blocks = (json["message"] as? [String: Any])?["content"] as? [Any],
      blocks.indices.contains(found.place.block), let block = blocks[found.place.block] as? [String: Any]
    else { return nil }
    return ShownBlock(row: json, block: block)
  }

  private static func readable(_ input: Any?, _ values: [String: Any]) -> String {
    if let command = values["command"] as? String ?? values["code"] as? String { return command }
    return input.map(prettyJSON) ?? ""
  }

  private static func text(_ content: Any?) -> String {
    switch content {
    case let text as String: text
    case let blocks as [Any]: blocks.map(blockText).joined(separator: "\n")
    case let content?: prettyJSON(content)
    case nil: ""
    }
  }

  private static func blockText(_ value: Any) -> String {
    guard let block = value as? [String: Any] else { return prettyJSON(value) }
    if let text = block["text"] as? String { return text }
    return switch block["type"] as? String {
    case "image": "[image]"
    case "document": "[document]"
    case "tool_reference": block["tool_name"] as? String ?? "[tool]"
    default: prettyJSON(block)
    }
  }

  private static func prettyJSON(_ value: Any) -> String {
    let options: JSONSerialization.WritingOptions = [
      .prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed,
    ]
    guard !(value is NSNull), let data = try? JSONSerialization.data(withJSONObject: value, options: options) else {
      return ""
    }
    return String(bytes: data, encoding: .utf8) ?? ""
  }
}

nonisolated extension DeviceChatEntry.Kind {
  fileprivate func isStep(_ toolUseID: String) -> Bool {
    guard case .step(let id, _, _) = self else { return false }
    return id == toolUseID
  }

  fileprivate func isShownResult(_ toolUseID: String) -> Bool {
    guard case .result(let id, _, let isHidden) = self else { return false }
    return id == toolUseID && !isHidden
  }
}

nonisolated enum ClaudeDiff {
  static let betweenHunks = "⋯"

  static func lines(_ hunks: [Any]) -> [DeviceChatDetails.Line]? {
    let parts = hunks.compactMap { ($0 as? [String: Any])?["lines"] as? [String] }.map { $0.compactMap(line) }
    guard !parts.isEmpty else { return nil }
    return Array(parts.joined(separator: [.same(betweenHunks)]))
  }

  static func lines(tool name: Any?, _ input: [String: Any]) -> [DeviceChatDetails.Line]? {
    switch name as? String {
    case "Write": return (input["content"] as? String).map { split($0).map { .added($0) } }
    case "Edit": return change(input)
    case "MultiEdit":
      let edits = (input["edits"] as? [[String: Any]] ?? []).compactMap(change)
      return edits.isEmpty ? nil : Array(edits.joined(separator: [.same(betweenHunks)]))
    default: return nil
    }
  }

  static func cut(_ lines: [DeviceChatDetails.Line], to limit: Int) -> (lines: [DeviceChatDetails.Line], isCut: Bool) {
    var left = limit
    var kept: [DeviceChatDetails.Line] = []
    for line in lines {
      let size = line.text.utf8.count + lineOverhead
      guard size <= left else {
        if kept.isEmpty { kept = [line.cut(to: limit)] }
        return (kept, true)
      }
      left -= size
      kept.append(line)
    }
    return (kept, false)
  }

  private static let lineOverhead = 16

  private static func line(_ text: String) -> DeviceChatDetails.Line? {
    let rest = String(text.dropFirst())
    return switch text.first {
    case "+": .added(rest)
    case "-": .removed(rest)
    case "\\": nil
    default: .same(rest)
    }
  }

  private static func change(_ edit: [String: Any]) -> [DeviceChatDetails.Line]? {
    guard let old = edit["old_string"] as? String, let new = edit["new_string"] as? String else { return nil }
    let before = split(old)
    let after = split(new)
    let shared = min(before.count, after.count)
    let head = zip(before, after).prefix { $0 == $1 }.count
    let tail = min(shared - head, zip(before.reversed(), after.reversed()).prefix { $0 == $1 }.count)
    return before.prefix(head).map { .same($0) }
      + before[head..<before.count - tail].map { .removed($0) }
      + after[head..<after.count - tail].map { .added($0) }
      + before.suffix(tail).map { .same($0) }
  }

  private static func split(_ text: String) -> [String] {
    guard !text.isEmpty else { return [] }
    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if lines.last?.isEmpty == true { lines.removeLast() }
    return lines
  }
}

nonisolated extension DeviceChatDetails.Line {
  fileprivate var text: String {
    switch self {
    case .same(let text), .removed(let text), .added(let text): text
    }
  }

  fileprivate func cut(to limit: Int) -> Self {
    let text = ClaudeConversation.cut(text, to: limit).text
    return switch self {
    case .same: .same(text)
    case .removed: .removed(text)
    case .added: .added(text)
    }
  }
}
