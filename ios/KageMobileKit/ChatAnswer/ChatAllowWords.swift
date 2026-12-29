import Foundation

/// What the card of a command says around it, and what the buttons of every decision say.
enum ChatAllowWords {
  struct Fact: Equatable {
    var name: String
    var value: String
    var isPath = false
  }

  static let title = "Claude asks to run this command on your Mac"
  static let folder = "Folder, as Claude Code names it"
  static let description = "Claude's own words about it, which may be wrong"
  static let timeLimit = "Time limit"
  static let background = "In the background"
  static let sandbox = "Claude Code's sandbox"
  static let wordsForClaude = "Tell Claude why not (optional)"
  /// Above the field on a phone on its side, where Don't Allow beside the field can be in sight alone.
  static let wordsForClaudeOnItsSide = "\(wordsForClaude). Allow Once is below."
  static let unshown = "Some lines above weren't on the screen yet. Scroll up through them, then back down."

  /// Everything beside the command itself, and nothing that wasn't handed to Kage's hook.
  static func facts(of command: ClaudeCommand) -> [Fact] {
    [
      Fact(name: folder, value: command.folder, isPath: true),
      command.runsInBackground.map {
        Fact(name: background, value: $0 ? "Yes, Claude goes on while it runs" : "No, Claude waits for it")
      },
      command.timeLimit.map { Fact(name: timeLimit, value: time($0)) },
      command.leavesTheSandbox.map {
        Fact(name: sandbox, value: $0 ? "Asks to run outside it" : "Doesn't ask to leave it")
      },
      command.description.map { Fact(name: description, value: $0) },
    ]
    .compactMap(\.self)
  }

  /// One text view draws nothing at all once it is higher than about 5,000 points.
  static let longestPiece = 400

  /// Text in the pieces it is drawn in, one below the other: a line is cut behind a space where it has one.
  static func pieces(of text: String) -> [String] {
    ClaudeCommand.lines(text).flatMap { line in
      var pieces: [String] = []
      var rest = line[...]
      while let end = endOfAPiece(rest) {
        pieces.append(String(rest[..<end]))
        rest = rest[end...]
      }
      return pieces + [String(rest)]
    }
  }

  private static func endOfAPiece(_ line: Substring) -> String.Index? {
    lengthOfAPiece(DrawnScalars(line)).map {
      line.unicodeScalars.index(line.startIndex, offsetBy: $0)
    }
  }

  /// How many of these go in the first of several pieces, nil when one holds them all. Counts what is drawn, also
  /// inside a character: one letter can carry thousands of codes.
  static func lengthOfAPiece(_ scalars: some Sequence<DrawnScalars.Drawn>) -> Int? {
    var (length, end) = (0, 0)
    var behindASpace: Int?
    for (index, drawn) in scalars.enumerated() {
      if !drawn.isAMarkOnALetter { end = index }
      length += drawn.text.unicodeScalars.count
      if length > longestPiece { return behindASpace ?? end }
      if drawn.isASpace { behindASpace = index + 1 }
    }
    return nil
  }

  static func button(_ decision: ClaudeDecision) -> String {
    switch decision {
    case .allow: "Allow Once"
    case .deny: "Don't Allow"
    }
  }

  static func said(_ decision: ClaudeDecision, about request: ClaudeRequest) -> String {
    let asked = request.change == nil ? "command" : "file change"
    return switch decision {
    case .allow: "Allow this \(asked) once"
    case .deny(nil): "Don't allow this \(asked)"
    case .deny(let words?): "Don't allow this \(asked): " + words
    }
  }

  static func help(_ decision: ClaudeDecision, about request: ClaudeRequest) -> String {
    switch decision {
    case .allow where request.change == nil: "Let Claude run this one command on the Mac"
    case .allow: "Let Claude make this one change on the Mac"
    case .deny: request.change == nil ? "Refuse this command" : "Refuse this file change"
    }
  }

  static func wordsStand(for request: ClaudeRequest) -> String {
    "Your words go with Don't Allow. Clear them to allow the \(request.change == nil ? "command" : "change")."
  }

  private static func time(_ milliseconds: Double) -> String {
    guard milliseconds >= 1, milliseconds <= 1e12, milliseconds == milliseconds.rounded() else {
      return "\(milliseconds) milliseconds"
    }
    return Duration.milliseconds(Int64(milliseconds))
      .formatted(
        .units(allowed: [.hours, .minutes, .seconds, .milliseconds], width: .wide)
          .locale(Locale(identifier: "en_US")))
  }
}
