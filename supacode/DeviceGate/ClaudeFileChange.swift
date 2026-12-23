import Foundation

/// What an Edit or a Write of Claude changes in the file on the disk, worked out from one read of it.
nonisolated struct ClaudeFileChange: Equatable, Sendable {
  nonisolated enum Kind: String, Sendable {
    case edited
    case created
    case overwritten
  }

  /// Lines count from 1, and their text comes without the line end.
  nonisolated enum Row: Equatable, Sendable {
    case goes(Int, String)
    case comes(Int, String)
    case stays(before: Int, after: Int, String)
  }

  /// Lines that stay as they are, also those drawn around a change.
  nonisolated struct Stay: Equatable, Sendable {
    var before: ClosedRange<Int>
    var after: ClosedRange<Int>
  }

  /// A line that goes and the one that comes for it, alike but for their spaces and tabs.
  nonisolated struct BlankDifference: Equatable, Sendable {
    var goes: Int
    var comes: Int
  }

  nonisolated struct Sides<Value: Equatable & Sendable>: Equatable, Sendable {
    var before: Value
    var after: Value
  }

  /// The real place, never the path as it was handed over.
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
  /// The SHA-256 of the bytes that were read, nil for a new file.
  var mark: Data?
}

nonisolated extension ClaudeFileChange {
  static let largestFile = 1 << 20
  static let longestDrawn = 32 << 10
  static let mostRows = 400
  static let linesAround = 3

  /// Why Kage gives no change. Never says a path or a value.
  nonisolated enum Silence: String, Error, CaseIterable, Sendable {
    case unknownMessage
    case notTheDefaultMode
    case helper
    case otherTool
    case unknownField
    case outsideTheProject
    case guardedPlace
    case hiddenName
    case link
    case otherSpelling
    case secondName
    case keyFile
    case notAFile
    case unreadable
    case noFolder
    case noFile
    case notPlainText
    case tooLarge
    case oldTextMissing
    case oldTextRepeated
    case oldTextEmpty
    case leavesTheLineEnd
    case nothingChanges
    case tooLong
  }
}
