import Foundation

/// Reads the rows of a Claude Code conversation file. The format is internal to Claude Code, so a row
/// or block that is not understood becomes an entry that says so and never ends the conversation.
nonisolated enum ClaudeConversation {
  static let longestText = 64 << 10
  static let longestSummary = 200

  nonisolated enum Reading: Equatable, Sendable {
    case message
    case brokenMessage
    case bookkeeping
    case unknown
  }

  nonisolated struct Row: Equatable, Sendable {
    var reading: Reading
    var entries: [DeviceChatEntry] = []
  }

  static func entryID(_ offset: Int64, _ block: Int) -> String { "\(offset).\(block)" }

  static func notShown(at offset: Int64) -> Row {
    Row(reading: .brokenMessage, entries: [entry(offset, 0, .notShown)])
  }

  static func row(_ data: Data, at offset: Int64) -> Row {
    if data.allSatisfy({ $0 == UInt8(ascii: " ") || $0 == UInt8(ascii: "\r") }) { return Row(reading: .bookkeeping) }
    guard let json = ClaudeJSON.object(data) else { return notShown(at: offset) }
    switch json["type"] as? String {
    case "user": return message(json, at: offset, userBlocks)
    case "assistant": return message(json, at: offset, assistantBlocks)
    case "attachment": return Row(reading: .bookkeeping, entries: queued(json, at: offset))
    case "system":
      let isCompacted = json["subtype"] as? String == "compact_boundary"
      return Row(reading: .bookkeeping, entries: isCompacted ? [entry(offset, 0, .compacted)] : [])
    case let type?: return Row(reading: bookkeeping.contains(type) ? .bookkeeping : .unknown)
    case nil: return Row(reading: .unknown)
    }
  }

  private static let bookkeeping: Set<String> = [
    "agent-color", "agent-name", "agent-setting", "ai-title", "api-request", "api-request-blob",
    "api-request-route", "api-request-shape", "artifact-autoreact-ledger", "artifact-comment-monitor",
    "atis-latch", "bridge-session", "call-started", "cost-state", "custom-title", "data-flow-incomplete",
    "data-flow-records", "derived-from", "file-history-delta", "file-history-snapshot", "frame-link",
    "history-suppression", "last-prompt", "mode", "permission-mode", "pr-link", "progress", "queue-operation",
    "relocated", "repl-mode", "session-owner", "summary", "tag", "tools-used", "worktree-state",
  ]

  private static let outOfView = ["isSidechain", "isMeta", "isVisibleInTranscriptOnly", "isCompactSummary"]

  private static func message(
    _ json: [String: Any], at offset: Int64, _ read: ([String: Any], [Any], Int64) -> [DeviceChatEntry]
  ) -> Row {
    let isOutOfView = outOfView.contains { json[$0] as? Bool == true }
    guard let blocks = blocks((json["message"] as? [String: Any])?["content"]) else {
      return isOutOfView ? Row(reading: .brokenMessage) : notShown(at: offset)
    }
    return Row(reading: .message, entries: isOutOfView ? [] : read(json, blocks, offset))
  }

  private static func blocks(_ content: Any?) -> [Any]? {
    if let text = content as? String { return [["type": "text", "text": text]] }
    return content as? [Any]
  }

  private static func entry(
    _ offset: Int64, _ block: Int, _ kind: DeviceChatEntry.Kind, isCut: Bool = false
  ) -> DeviceChatEntry {
    DeviceChatEntry(id: entryID(offset, block), kind: kind, isCut: isCut)
  }
}

nonisolated extension ClaudeConversation {
  private static func userBlocks(_ json: [String: Any], _ blocks: [Any], _ offset: Int64) -> [DeviceChatEntry] {
    if let origin = json["origin"] as? [String: Any], origin["kind"] as? String != "human" { return [] }
    let hidden = Set(json["hiddenToolUseIds"] as? [String] ?? [])
    var entries: [DeviceChatEntry] = []
    var typed: [(index: Int, block: [String: Any])] = []
    for (index, value) in blocks.enumerated() {
      guard let block = value as? [String: Any], let type = block["type"] as? String else {
        entries.append(entry(offset, index, .notShown))
        continue
      }
      switch type {
      case "text" where block["text"] is String, "image": typed.append((index, block))
      case _ where type.hasSuffix("tool_result"): entries.append(result(block, hidden, offset, index))
      default: entries.append(entry(offset, index, .notShown))
      }
    }
    return (said(typed, offset).map { [$0] } ?? []) + entries
  }

  private static func said(_ blocks: [(index: Int, block: [String: Any])], _ offset: Int64) -> DeviceChatEntry? {
    let texts = blocks.compactMap { ($0.block["text"] as? String).flatMap(ClaudeUserText.shown) }
    let images = blocks.count { $0.block["type"] as? String == "image" }
    guard let first = blocks.first, !texts.isEmpty || images > 0 else { return nil }
    let text = cut(texts.joined(separator: "\n\n"), to: longestText)
    return entry(offset, first.index, .user(text: text.text, images: images), isCut: text.isCut)
  }

  private static func queued(_ json: [String: Any], at offset: Int64) -> [DeviceChatEntry] {
    guard !outOfView.contains(where: { json[$0] as? Bool == true }),
      let attachment = json["attachment"] as? [String: Any], attachment["type"] as? String == "queued_command",
      attachment["isMeta"] as? Bool != true,
      (attachment["origin"] as? [String: Any])?["kind"] as? String == "human"
    else { return [] }
    guard let blocks = blocks(attachment["prompt"]) else { return [entry(offset, 0, .notShown)] }
    return userBlocks([:], blocks, offset)
  }

  private static func assistantBlocks(_ json: [String: Any], _ blocks: [Any], _ offset: Int64) -> [DeviceChatEntry] {
    if json["isApiErrorMessage"] as? Bool == true {
      let texts = blocks.compactMap { ($0 as? [String: Any])?["text"] as? String }
      let text = cut(texts.joined(separator: "\n\n"), to: longestText)
      return [entry(offset, 0, .problem(text: text.text), isCut: text.isCut)]
    }
    return blocks.enumerated().compactMap { index, value in
      guard let block = value as? [String: Any], let type = block["type"] as? String else {
        return entry(offset, index, .notShown)
      }
      switch type {
      case "thinking", "redacted_thinking": return nil
      case "text":
        guard let text = block["text"] as? String else { return entry(offset, index, .notShown) }
        guard !ClaudeUserText.isBlank(text) else { return nil }
        let shown = cut(text, to: longestText)
        return entry(offset, index, .assistant(text: shown.text), isCut: shown.isCut)
      case _ where type.hasSuffix("tool_use"):
        guard let id = block["id"] as? String, let name = block["name"] as? String else {
          return entry(offset, index, .notShown)
        }
        return entry(offset, index, .step(toolUseID: id, name: name, summary: summary(block["input"])))
      case _ where type.hasSuffix("tool_result"): return result(block, [], offset, index)
      default: return entry(offset, index, .notShown)
      }
    }
  }

  private static func result(
    _ block: [String: Any], _ hidden: Set<String>, _ offset: Int64, _ index: Int
  ) -> DeviceChatEntry {
    guard let id = block["tool_use_id"] as? String else { return entry(offset, index, .notShown) }
    let type = (block["content"] as? [String: Any])?["type"] as? String
    let isError = block["is_error"] as? Bool == true || type?.hasSuffix("_error") == true
    return entry(offset, index, .result(toolUseID: id, isError: isError, isHidden: hidden.contains(id)))
  }

  private static let summaryKeys = [
    "description", "file_path", "command", "pattern", "query", "prompt", "url", "code",
  ]

  private static func summary(_ input: Any?) -> String {
    guard let input = input as? [String: Any] else { return "" }
    let words = summaryKeys.lazy.compactMap { input[$0] as? String }
      .map { $0.prefix(longestSummary * 8).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
      .first { !$0.isEmpty }
    return String((words ?? "").prefix(longestSummary))
  }

  static func cut(_ text: String, to limit: Int) -> (text: String, isCut: Bool) {
    guard text.utf8.count > limit else { return (text, false) }
    var end = text.utf8.index(text.startIndex, offsetBy: limit)
    while end > text.startIndex, end.samePosition(in: text.unicodeScalars) == nil {
      end = text.utf8.index(before: end)
    }
    return (String(text[..<end]), true)
  }
}

nonisolated enum ClaudeUserText {
  private static let notTyped = [
    "<task-notification", "<local-command-caveat", "<local-command-stdout", "<local-command-stderr",
    "<system-reminder", "<bash-stdout", "<bash-stderr", "<artifact-content-authored-by-others",
  ]

  static func shown(_ text: String) -> String? {
    let start = text.drop(while: \.isWhitespace)
    guard !start.isEmpty, !notTyped.contains(where: start.hasPrefix) else { return nil }
    if start.hasPrefix("<command-name>") || start.hasPrefix("<command-message>"),
      let name = inside("command-name", of: text)
    {
      let arguments = inside("command-args", of: text) ?? ""
      return arguments.isEmpty ? name : name + " " + arguments
    }
    if start.hasPrefix("<bash-input>"), let command = inside("bash-input", of: text) { return "! " + command }
    return text
  }

  static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

  private static func inside(_ tag: String, of text: String) -> String? {
    guard let start = text.range(of: "<\(tag)>"),
      let end = text.range(of: "</\(tag)>", range: start.upperBound..<text.endIndex)
    else { return nil }
    return text[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

nonisolated enum ClaudeJSON {
  static func object(_ data: Data) -> [String: Any]? {
    let value = try? JSONSerialization.jsonObject(with: data)
    return (value ?? (try? JSONSerialization.jsonObject(with: withoutHalfCharacters(data)))) as? [String: Any]
  }

  /// JavaScript can cut a string in the middle of a UTF-16 pair and still write it as JSON, which Foundation refuses.
  private static func withoutHalfCharacters(_ data: Data) -> Data {
    var bytes = [UInt8](data)
    var index = 0
    while index + 1 < bytes.count {
      guard bytes[index] == UInt8(ascii: "\\") else {
        index += 1
        continue
      }
      guard let unit = escapedUnit(bytes, at: index) else {
        index += 2
        continue
      }
      if (0xD800..<0xDC00).contains(unit), let next = escapedUnit(bytes, at: index + 6),
        (0xDC00..<0xE000).contains(next)
      {
        index += 12
        continue
      }
      if (0xD800..<0xE000).contains(unit) { bytes.replaceSubrange(index + 2..<index + 6, with: Array("fffd".utf8)) }
      index += 6
    }
    return Data(bytes)
  }

  private static func escapedUnit(_ bytes: [UInt8], at index: Int) -> UInt16? {
    guard index + 6 <= bytes.count, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u") else {
      return nil
    }
    return String(bytes: bytes[index + 2..<index + 6], encoding: .utf8).flatMap { UInt16($0, radix: 16) }
  }
}
