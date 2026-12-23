import Foundation

/// A file change Claude asks permission for, worked out by Kage from the file on the Mac.
///
/// Equal means equal bytes. Swift takes two spellings of one accented letter for the same text.
nonisolated struct ClaudeChange: Codable, Sendable {
  static let toolNames = ["Edit", "Write"]

  nonisolated enum Kind: String, Codable, Sendable {
    case edited
    case created
    case overwritten
  }

  /// Lines count from 1, and their text comes without the line end.
  nonisolated enum Row: Sendable {
    case goes(Int, String)
    case comes(Int, String)
    case stays(before: Int, after: Int, String)
  }

  /// Lines that stay as they are, also those drawn around a change.
  nonisolated struct Stay: Codable, Equatable, Sendable {
    var before: ClosedRange<Int>
    var after: ClosedRange<Int>
  }

  /// A line that goes and the one that comes for it, alike but for their spaces and tabs.
  nonisolated struct BlankDifference: Codable, Equatable, Sendable {
    var goes: Int
    var comes: Int
  }

  nonisolated struct Sides<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var before: Value
    var after: Value
  }

  /// The real place of the file, never the path as Claude named it.
  var place: String
  var kind: Kind
  /// Of an Edit how often the old text stands in the file, of a Write how many stretches of lines change.
  var places: Int
  var lineCount: Sides<Int>
  var lacksLastLineEnd: Sides<Bool>
  /// Every line that goes or comes, with three lines around it.
  var hunks: [[Row]]
  var stays: [Stay]
  var blankDifferences: [BlankDifference]
}

nonisolated extension ClaudeChange: Equatable {
  static func == (one: Self, other: Self) -> Bool {
    one.place.utf8.elementsEqual(other.place.utf8) && one.kind == other.kind && one.places == other.places
      && one.lineCount == other.lineCount && one.lacksLastLineEnd == other.lacksLastLineEnd
      && one.hunks == other.hunks && one.stays == other.stays && one.blankDifferences == other.blankDifferences
  }
}

nonisolated extension ClaudeChange.Row {
  /// The line's number before the change, nil for one that comes.
  var before: Int? {
    switch self {
    case .goes(let number, _), .stays(let number, _, _): number
    case .comes: nil
    }
  }

  /// The line's number after the change, nil for one that goes.
  var after: Int? {
    switch self {
    case .comes(let number, _), .stays(_, let number, _): number
    case .goes: nil
    }
  }

  var text: String {
    switch self {
    case .goes(_, let text), .comes(_, let text), .stays(_, _, let text): text
    }
  }
}

nonisolated extension ClaudeChange.Row: Equatable {
  static func == (one: Self, other: Self) -> Bool {
    one.before == other.before && one.after == other.after && one.text.utf8.elementsEqual(other.text.utf8)
  }
}

/// A row says what becomes of its line by the numbers it has.
nonisolated extension ClaudeChange.Row: Codable {
  private nonisolated enum CodingKeys: String, CodingKey {
    case before
    case after
    case text
  }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    let text = try values.decode(String.self, forKey: .text)
    let before = try values.decodeIfPresent(Int.self, forKey: .before)
    let after = try values.decodeIfPresent(Int.self, forKey: .after)
    switch (before, after) {
    case (let before?, let after?): self = .stays(before: before, after: after, text)
    case (let before?, nil): self = .goes(before, text)
    case (nil, let after?): self = .comes(after, text)
    case (nil, nil):
      throw DecodingError.dataCorruptedError(forKey: .before, in: values, debugDescription: "A row without a number")
    }
  }

  func encode(to encoder: any Encoder) throws {
    var values = encoder.container(keyedBy: CodingKeys.self)
    try values.encodeIfPresent(before, forKey: .before)
    try values.encodeIfPresent(after, forKey: .after)
    try values.encode(text, forKey: .text)
  }
}
