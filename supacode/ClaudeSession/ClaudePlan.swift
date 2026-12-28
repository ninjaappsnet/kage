import Foundation

/// The plan Claude waits with at the end of plan mode, as its hook was handed it. Its file's place never reaches a
/// device.
nonisolated struct ClaudePlan: Codable, Equatable, Sendable {
  static let toolName = "ExitPlanMode"
  /// Claude Code's word for the permission mode it plans in.
  static let mode = "plan"
  /// How much fits on a card.
  static let longest = 32 << 10
  static let mostLines = 400

  var text: String
  /// Whether a device may approve it. Only for an app that asks, while the person lets their devices approve plans.
  var approval: ClaudePlanApproval?
}

/// A word on approving an app doesn't know says nothing and leaves the plan readable.
nonisolated extension ClaudePlan {
  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    text = try values.decode(String.self, forKey: .text)
    approval = try? values.decode(ClaudePlanApproval.self, forKey: .approval)
  }
}

nonisolated extension ClaudePlan {
  private nonisolated enum Field: String, CodingKey, CaseIterable {
    case plan
    case file = "planFilePath"
    case allowed = "allowedPrompts"
  }

  private nonisolated struct Input: Decodable {
    var plan: String
    var file: String?
    var allowed: [[String: String]] = []

    init(from decoder: any Decoder) throws {
      let values = try decoder.container(keyedBy: Field.self)
      plan = try values.decode(String.self, forKey: .plan)
      if values.contains(.file) { file = try values.decode(String.self, forKey: .file) }
      if values.contains(.allowed) { allowed = try values.decode([[String: String]].self, forKey: .allowed) }
    }
  }

  private nonisolated struct Message: Decodable {
    var input: Input

    private enum CodingKeys: String, CodingKey { case input = "tool_input" }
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

  /// The place of the plan's file, when an approval that hands `input` back approves the text on the card and nothing
  /// else: some texts of Claude Code's `message` don't survive being written again.
  static func fileToApprove(_ input: Data, of message: Data) -> String? {
    guard let back = try? JSONDecoder().decode(Input.self, from: input), back.allowed.isEmpty,
      let given = try? JSONDecoder().decode(Message.self, from: message).input,
      let file = back.file, file.utf8.first == UInt8(ascii: "/"),
      back.plan.utf8.elementsEqual(given.plan.utf8), file.utf8.elementsEqual((given.file ?? "").utf8)
    else { return nil }
    return file
  }

  var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

  /// A line end that ends the text begins no other line.
  var isTooLong: Bool {
    let lineEnd = UInt8(ascii: "\n")
    let lines = text.utf8.count { $0 == lineEnd } + (text.utf8.last == lineEnd ? 0 : 1)
    return text.utf8.count > Self.longest || lines > Self.mostLines
  }

  /// The words Claude is sent back to its plan with. The only other answer to a plan names a mode
  /// (``ClaudeRequestAnswer/mode``) and approves it.
  static func words(in answer: ClaudeRequestAnswer.Content) -> String? {
    guard case .decision(.deny(let words?)) = answer, ClaudeChoice.isSayable(words) else { return nil }
    return words
  }
}

/// The permission mode Claude goes on in once its plan was approved, in Claude Code's own words. Kage sets no other.
nonisolated enum ClaudeModeAfterPlan: String, CaseIterable, Codable, Sendable {
  case alwaysAsks = "default"
  case changesFiles = "acceptEdits"
  case auto

  /// A later Claude Code may ignore the mode. With auto it then asks as much or more, with the others it may ask less.
  var needsATriedVersion: Bool { self != .auto }
}

/// What a listed plan says about approving it from a device.
nonisolated enum ClaudePlanApproval: Equatable, Sendable {
  case offered(ClaudeModeAfterPlan)
  /// The asking Claude's own version, which can be older than the installed one, when it is a whole one.
  case untried(version: String?)
  /// For any other reason, which is not told.
  case onlyOnTheMac

  private static let longestVersion = 20

  static func isWholeVersion(_ text: String) -> Bool {
    let digits = UInt8(ascii: "0")...UInt8(ascii: "9")
    let parts = text.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
    return text.utf8.count <= longestVersion && parts.count == 3
      && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(digits.contains) }
  }
}

nonisolated extension ClaudePlanApproval: Codable {
  private nonisolated enum CodingKeys: CodingKey {
    case mode
    case reason
    case version
  }

  private nonisolated enum Reason: String, Codable {
    case untried
    case onlyOnTheMac
  }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    guard values.contains(.mode) != values.contains(.reason) else {
      throw DecodingError.dataCorruptedError(
        forKey: .mode, in: values, debugDescription: "Either a mode or a reason against one")
    }
    if values.contains(.mode) {
      self = .offered(try values.decode(ClaudeModeAfterPlan.self, forKey: .mode))
      return
    }
    switch try values.decode(Reason.self, forKey: .reason) {
    case .untried:
      let version = try values.decodeIfPresent(String.self, forKey: .version)
      self = .untried(version: version.flatMap { Self.isWholeVersion($0) ? $0 : nil })
    case .onlyOnTheMac: self = .onlyOnTheMac
    }
  }

  func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .offered(let mode): try values.encode(mode, forKey: .mode)
    case .untried(let version):
      try values.encode(Reason.untried, forKey: .reason)
      try values.encodeIfPresent(version, forKey: .version)
    case .onlyOnTheMac: try values.encode(Reason.onlyOnTheMac, forKey: .reason)
    }
  }
}
