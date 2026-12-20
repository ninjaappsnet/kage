import Foundation

/// One question of Claude, word for word as Claude Code handed it to Kage's hook.
nonisolated struct ClaudeQuestion: Codable, Equatable, Sendable {
  nonisolated struct Option: Codable, Equatable, Sendable {
    var label: String
    var description: String
  }

  var text: String
  var header: String
  var options: [Option]
  var allowsSeveral: Bool
}

/// What a person chose for one question: options by their labels, words of their own, or both where several are
/// allowed.
nonisolated struct ClaudeChoice: Codable, Equatable, Sendable {
  static let longestOwn = 4_000

  var labels: [String] = []
  var own: String?

  func fits(_ question: ClaudeQuestion) -> Bool {
    let known = question.options.map(\.label)
    guard Set(labels).count == labels.count, labels.allSatisfy(known.contains) else { return false }
    if let own, !Self.isSayable(own) { return false }
    let count = labels.count + (own == nil ? 0 : 1)
    return question.allowsSeveral ? count > 0 : count == 1
  }

  private static func isSayable(_ words: String) -> Bool {
    words.count <= longestOwn && !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !words.unicodeScalars.contains {
        $0.properties.generalCategory == .control && !"\n\t".unicodeScalars.contains($0)
      }
  }
}

/// The input of Claude's question tool. A form Kage doesn't know, where something could stay unsaid, is none.
nonisolated struct ClaudeQuestions: Equatable, Sendable {
  static let toolName = "AskUserQuestion"
  static let longestInput = 32 << 10
  private static let knownKeys: Set<String> = ["questions", "metadata"]
  private static let knownQuestionKeys: Set<String> = ["question", "header", "multiSelect", "options"]
  private static let knownOptionKeys: Set<String> = ["label", "description"]

  private nonisolated struct Input: Decodable {
    nonisolated struct Question: Decodable {
      var question: String
      var header: String
      var multiSelect: Bool?
      var options: [ClaudeQuestion.Option]
    }

    var questions: [Question]
  }

  let questions: [ClaudeQuestion]
  private let input: Data

  init?(input: Data) {
    guard input.count <= Self.longestInput, Self.hasOnlyKnownKeys(input),
      let decoded = try? JSONDecoder().decode(Input.self, from: input)
    else { return nil }
    let questions = decoded.questions.map {
      ClaudeQuestion(
        text: $0.question, header: $0.header, options: $0.options, allowsSeveral: $0.multiSelect ?? false)
    }
    guard !questions.isEmpty, Self.areDistinctWords(questions.map(\.text)),
      questions.allSatisfy({ !$0.options.isEmpty && Self.areDistinctWords($0.options.map(\.label)) })
    else { return nil }
    self.questions = questions
    self.input = input
  }

  /// Claude's own input with one answer for every question, or nil when the choices don't fit the questions.
  func answered(with choices: [ClaudeChoice]) -> Data? {
    guard choices.count == questions.count, zip(choices, questions).allSatisfy({ $0.fits($1) }),
      var json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any]
    else { return nil }
    var answers: [String: Any] = [:]
    for (choice, question) in zip(choices, questions) {
      let said = question.options.map(\.label).filter(choice.labels.contains) + [choice.own].compactMap(\.self)
      answers[question.text] = question.allowsSeveral ? said : said[0]
    }
    json["answers"] = answers
    return try? JSONSerialization.data(withJSONObject: json)
  }

  private static func hasOnlyKnownKeys(_ input: Data) -> Bool {
    guard let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
      knownKeys.isSuperset(of: json.keys), let questions = json["questions"] as? [[String: Any]]
    else { return false }
    return questions.allSatisfy { question in
      guard let options = question["options"] as? [[String: Any]] else { return false }
      return knownQuestionKeys.isSuperset(of: question.keys)
        && options.allSatisfy { knownOptionKeys.isSuperset(of: $0.keys) }
    }
  }

  private static func areDistinctWords(_ words: [String]) -> Bool {
    Set(words).count == words.count
      && words.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  }
}
