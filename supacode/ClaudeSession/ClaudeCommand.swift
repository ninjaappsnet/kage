import Foundation

/// A shell command Claude Code asks permission for, with everything its hook was handed about it.
nonisolated struct ClaudeCommand: Codable, Equatable, Sendable {
  static let toolName = "Bash"

  var text: String
  /// Claude Code's own word for where it runs.
  var folder: String
  /// Claude's own words about the command, which may say something else than it does.
  var description: String?
  /// In milliseconds.
  var timeLimit: Double?
  var runsInBackground: Bool?
  var leavesTheSandbox: Bool?
}

nonisolated extension ClaudeCommand {
  /// The most a card draws to its last line at the largest text size (`ChatAllowCardTests`).
  static let longestInput = 32 << 10
  static let mostLines = 400

  nonisolated enum Problem: Error, Equatable {
    /// A field Kage doesn't know, or one that holds something else than it used to.
    case field(String)
    case tooLong
    case unreadable

    /// For the log: never a value, and of a name only what a name of Claude Code's looks like.
    var words: String {
      switch self {
      case .field(let name) where name.count <= 40 && name.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "_") }):
        "Kage doesn't know its field \(name), or what it holds."
      case .field: "It has a field Kage doesn't know."
      case .tooLong: "It is too long for the card."
      case .unreadable: "It isn't one Kage can read."
      }
    }
  }

  private nonisolated enum Field: String, CodingKey, CaseIterable {
    case command
    case description
    case timeout
    case runsInBackground = "run_in_background"
    case leavesTheSandbox = "dangerouslyDisableSandbox"
  }

  private nonisolated struct Input: Decodable {
    var command: String
    var description: String?
    var timeout: Double?
    var runsInBackground: Bool?
    var leavesTheSandbox: Bool?

    init(from decoder: any Decoder) throws {
      let values = try decoder.container(keyedBy: Field.self)
      command = try values.decode(String.self, forKey: .command)
      description = try Self.given(.description, in: values)
      timeout = try Self.given(.timeout, in: values)
      runsInBackground = try Self.given(.runsInBackground, in: values)
      leavesTheSandbox = try Self.given(.leavesTheSandbox, in: values)
    }

    private static func given<Value: Decodable>(
      _ field: Field, in values: KeyedDecodingContainer<Field>
    ) throws -> Value? {
      guard values.contains(field) else { return nil }
      do { return try values.decode(Value.self, forKey: field) } catch { throw Problem.field(field.rawValue) }
    }
  }

  /// Also a line break behind a carriage return, which Swift counts as one character.
  static func lines(_ text: String) -> [String] {
    text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
  }

  static func read(_ input: Data, folder: String) -> Result<ClaudeCommand, Problem> {
    guard input.count + folder.utf8.count <= longestInput else { return .failure(.tooLong) }
    guard let json = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any], folder.hasPrefix("/") else {
      return .failure(.unreadable)
    }
    if let unknown = json.keys.sorted().first(where: { Field(rawValue: $0) == nil }) {
      return .failure(.field(unknown))
    }
    let given: Input
    do {
      given = try JSONDecoder().decode(Input.self, from: input)
    } catch let problem as Problem {
      return .failure(problem)
    } catch {
      return .failure(.field(Field.command.rawValue))
    }
    guard !given.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.unreadable) }
    let breaks = [given.command, folder, given.description ?? ""].map { lines($0).count - 1 }.reduce(0, +)
    guard breaks < mostLines else { return .failure(.tooLong) }
    return .success(
      ClaudeCommand(
        text: given.command, folder: folder, description: given.description, timeLimit: given.timeout,
        runsInBackground: given.runsInBackground, leavesTheSandbox: given.leavesTheSandbox))
  }
}

nonisolated enum ClaudeDecision: Equatable, Sendable {
  /// This one call, as it was asked.
  case allow
  case deny(words: String? = nil)

  var isSayable: Bool {
    if case .deny(let words?) = self { return ClaudeChoice.isSayable(words) }
    return true
  }
}
