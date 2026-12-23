import Foundation

/// A change as it is shown, and a look at whether the file is still the one it was worked out from.
nonisolated struct ClaudeChangeLastLook: Sendable {
  typealias WorkOut = (ClaudeFileChangeReader.Reading) throws(ClaudeFileChange.Silence) -> ClaudeFileChange

  let change: ClaudeChange
  private let path: String
  private let shown: ClaudeFileChangeReader.Found
  private let reader: ClaudeFileChangeReader

  init(
    _ message: Data, _ reader: ClaudeFileChangeReader, workOut: WorkOut = ClaudeFileChangeReader.change(from:)
  ) throws(ClaudeFileChange.Silence) {
    let reading = try reader.read(message)
    change = ClaudeChange(try workOut(reading))
    (path, shown, self.reader) = (reading.path, reading.found, reader)
  }

  /// Asks every guard of the reader again and compares place and bytes, never size, time or number alone. Works nothing
  /// out, so that the allowance follows the read at once.
  func isAsShown() -> Bool {
    guard let found = try? reader.find(path) else { return false }
    return found.place.utf8.elementsEqual(shown.place.utf8) && found.text == shown.text
  }
}

nonisolated extension ClaudeChange {
  init(_ change: ClaudeFileChange) {
    self.init(
      place: change.place, kind: Kind(change.kind), places: change.places,
      lineCount: Sides(before: change.lineCount.before, after: change.lineCount.after),
      lacksLastLineEnd: Sides(before: change.lacksLastLineEnd.before, after: change.lacksLastLineEnd.after),
      hunks: change.hunks.map { $0.map(Row.init) },
      stays: change.stays.map { Stay(before: $0.before, after: $0.after) },
      blankDifferences: change.blankDifferences.map { BlankDifference(goes: $0.goes, comes: $0.comes) })
  }
}

nonisolated extension ClaudeChange.Kind {
  fileprivate init(_ kind: ClaudeFileChange.Kind) {
    self =
      switch kind {
      case .edited: .edited
      case .created: .created
      case .overwritten: .overwritten
      }
  }
}

nonisolated extension ClaudeChange.Row {
  fileprivate init(_ row: ClaudeFileChange.Row) {
    self =
      switch row {
      case .goes(let number, let text): .goes(number, text)
      case .comes(let number, let text): .comes(number, text)
      case .stays(let before, let after, let text): .stays(before: before, after: after, text)
      }
  }
}
