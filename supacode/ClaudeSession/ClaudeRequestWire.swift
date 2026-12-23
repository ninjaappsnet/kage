import Foundation

nonisolated struct ClaudeRequest: Equatable, Identifiable, Sendable {
  nonisolated enum Content: Equatable, Sendable {
    case questions([ClaudeQuestion])
    case command(ClaudeCommand)
  }

  var id: UUID
  var content: Content

  init(id: UUID, questions: [ClaudeQuestion]) { (self.id, content) = (id, .questions(questions)) }

  init(id: UUID, command: ClaudeCommand) { (self.id, content) = (id, .command(command)) }

  var questions: [ClaudeQuestion] {
    if case .questions(let questions) = content { questions } else { [] }
  }

  var command: ClaudeCommand? {
    if case .command(let command) = content { command } else { nil }
  }
}

/// A question is written as an app from before commands reads it.
nonisolated extension ClaudeRequest: Codable {
  private nonisolated enum CodingKeys: String, CodingKey {
    case id
    case questions
    case command
  }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let id = try values.decode(UUID.self, forKey: .id)
    guard values.contains(.command) else {
      self.init(id: id, questions: try values.decode([ClaudeQuestion].self, forKey: .questions))
      return
    }
    guard !values.contains(.questions) else {
      throw DecodingError.dataCorruptedError(forKey: .command, in: values, debugDescription: "Two kinds in one request")
    }
    self.init(id: id, command: try values.decode(ClaudeCommand.self, forKey: .command))
  }

  func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(id, forKey: .id)
    switch content {
    case .questions(let questions): try values.encode(questions, forKey: .questions)
    case .command(let command): try values.encode(command, forKey: .command)
    }
  }
}

nonisolated struct ClaudeWaiting: Codable, Equatable, Sendable {
  nonisolated enum Kind: String, Codable, Sendable {
    case question
    case permission
    case other
  }

  var kind: Kind
  /// Claude Code's own short words, which it cuts; nil when Kage didn't hear them.
  var words: String?
}

nonisolated struct ClaudeRequestList: Codable, Equatable, Sendable {
  var requests: [ClaudeRequest] = []
  var waiting: ClaudeWaiting?
}

nonisolated struct ClaudeRequestAnswer: Equatable, Sendable {
  nonisolated enum Content: Equatable, Sendable {
    case choices([ClaudeChoice])
    case decision(ClaudeDecision)
  }

  var request: UUID
  var tap: UUID
  var content: Content

  init(request: UUID, tap: UUID, choices: [ClaudeChoice]) {
    (self.request, self.tap, content) = (request, tap, .choices(choices))
  }

  init(request: UUID, tap: UUID, decision: ClaudeDecision) {
    (self.request, self.tap, content) = (request, tap, .decision(decision))
  }

  var choices: [ClaudeChoice] {
    if case .choices(let choices) = content { choices } else { [] }
  }

  var decision: ClaudeDecision? {
    if case .decision(let decision) = content { decision } else { nil }
  }
}

nonisolated extension ClaudeRequestAnswer: Codable {
  private nonisolated enum CodingKeys: String, CodingKey {
    case request
    case tap
    case choices
    case decision
    case words
  }

  private nonisolated enum Decision: String, Codable {
    case allow
    case deny
  }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let request = try values.decode(UUID.self, forKey: .request)
    let tap = try values.decode(UUID.self, forKey: .tap)
    guard values.contains(.decision) else {
      self.init(request: request, tap: tap, choices: try values.decode([ClaudeChoice].self, forKey: .choices))
      return
    }
    let decision = try values.decode(Decision.self, forKey: .decision)
    let words = try values.decodeIfPresent(String.self, forKey: .words)
    guard !values.contains(.choices), decision == .deny || !values.contains(.words) else {
      throw DecodingError.dataCorruptedError(
        forKey: .decision, in: values, debugDescription: "More than a decision in one answer")
    }
    self.init(request: request, tap: tap, decision: decision == .allow ? .allow : .deny(words: words))
  }

  func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encode(request, forKey: .request)
    try values.encode(tap, forKey: .tap)
    switch content {
    case .choices(let choices): try values.encode(choices, forKey: .choices)
    case .decision(.allow): try values.encode(Decision.allow, forKey: .decision)
    case .decision(.deny(let words)):
      try values.encode(Decision.deny, forKey: .decision)
      try values.encodeIfPresent(words, forKey: .words)
    }
  }
}

nonisolated enum ClaudeAnswerReply: String, Codable, Sendable {
  /// Handed to the hook that asked. Whether Claude took it, or the Mac was faster, nobody learns.
  case sent
  case other
  case closed
  case refused
}

nonisolated enum ClaudeRequestQuery: String, Sendable {
  case owner = "claude-request-owner"
  case ask = "claude-request"
  case list = "claude-requests"
  case answer = "claude-answer"

  /// With it a list holds commands too. Only an app that can show them says it.
  static let withCommands = "commands"
}

/// What a request of Claude's is about. Each has a switch of its own.
nonisolated enum ClaudeRequestKind: CaseIterable, Sendable {
  case question
  case command

  /// The tools whose requests Claude Code hands to Kage's hook. The hook is silent for Monitor, whose command goes on
  /// running: named here, it no longer comes as a request of Bash.
  var hookedTools: [String] {
    switch self {
    case .question: [ClaudeQuestions.toolName]
    case .command: [ClaudeCommand.toolName, "Monitor"]
    }
  }

  /// The word a Kage says when devices may answer this kind. A Kage from before commands knows only the first.
  var mayAnswer: String {
    switch self {
    case .question: "mayAnswer"
    case .command: "mayAnswerCommands"
    }
  }
}
