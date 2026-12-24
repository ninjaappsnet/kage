import Foundation

/// The plan Claude waits with at the end of plan mode, as its hook was handed it. The plan's file is never opened and
/// its place never passed on.
nonisolated struct ClaudePlan: Codable, Equatable, Sendable {
  static let toolName = "ExitPlanMode"
  /// Claude Code's word for the permission mode it plans in.
  static let mode = "plan"
  /// How much fits on a card.
  static let longest = 32 << 10
  static let mostLines = 400

  var text: String
}

nonisolated extension ClaudePlan {
  private nonisolated enum Field: String, CodingKey, CaseIterable {
    case plan
    case file = "planFilePath"
    case allowed = "allowedPrompts"
  }

  private nonisolated struct Input: Decodable {
    var plan: String

    init(from decoder: any Decoder) throws {
      let values = try decoder.container(keyedBy: Field.self)
      plan = try values.decode(String.self, forKey: .plan)
      if values.contains(.file) { _ = try values.decode(String.self, forKey: .file) }
      if values.contains(.allowed) { _ = try values.decode([[String: String]].self, forKey: .allowed) }
    }
  }

  /// Nil for a plan without a word, and for an input with a field Kage doesn't know or one of another type.
  init?(input: Data) {
    guard let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
      json.keys.allSatisfy({ Field(rawValue: $0) != nil }),
      let given = try? JSONDecoder().decode(Input.self, from: input)
    else { return nil }
    self.init(text: given.plan)
    if isBlank { return nil }
  }

  var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  /// A line end that ends the text begins no other line.
  var isTooLong: Bool {
    let lineEnd = UInt8(ascii: "\n")
    let lines = text.utf8.count { $0 == lineEnd } + (text.utf8.last == lineEnd ? 0 : 1)
    return text.utf8.count > Self.longest || lines > Self.mostLines
  }

  /// The words Claude is sent back to its plan with, the only answer to a plan. Everything else an app may say is none.
  static func words(in answer: ClaudeRequestAnswer.Content) -> String? {
    guard case .decision(.deny(let words?)) = answer, ClaudeChoice.isSayable(words) else { return nil }
    return words
  }
}
