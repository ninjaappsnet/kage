import Foundation

/// Marks typed one after the other, and what was in sight before the last of them. A screen that shows just that and
/// the mark is later than every key typed before it, because the mark is another one than the last of any message.
nonisolated struct SayMarks: Equatable, Sendable {
  static let all: [Unicode.Scalar] = [".", ",", ";", ":"]

  static func following(_ mark: Unicode.Scalar?) -> Unicode.Scalar {
    let place = mark.flatMap { all.firstIndex(of: $0) } ?? all.count - 1
    return all[(place + 1) % all.count]
  }

  var typed: [Unicode.Scalar]
  var before: Sight

  /// What else stands in the prompt, and how many of the marks stand there in a row, or nil when this screen doesn't
  /// show that the last one was typed. It stands where the cursor was, which can be inside a draft.
  func leave(_ now: Sight) -> (others: Sight, count: Int)? {
    guard let mark = typed.last else { return nil }
    let place = now.letters.indices.reversed().first { index in
      guard now.letters[index] == mark else { return false }
      var others = now
      others.letters.remove(at: index)
      return before.isSame(as: others)
    }
    guard let place else { return nil }
    let count = zip(now.letters[...place].reversed(), typed.reversed()).prefix { $0 == $1 }.count
    var others = now
    others.letters.removeSubrange((place + 1 - count)...place)
    return (others, count)
  }
}

nonisolated extension SayMarks {
  /// The letters of the prompt that are in sight, without white space, and whether white space stands there too. Only
  /// the end of a tall one is in sight.
  nonisolated struct Sight: Equatable, Sendable {
    static let empty = Sight(letters: [], isWhole: true, hasWhiteSpace: false)

    var letters: [Unicode.Scalar]
    var isWhole: Bool
    var hasWhiteSpace: Bool

    /// White space in sight says nothing about the rows that are not.
    var isEmpty: Bool { isWhole && letters.isEmpty && !hasWhiteSpace }
    var isALoneMark: Bool { isWhole && !hasWhiteSpace && letters.count == 1 && SayMarks.all.contains(letters[0]) }
    /// Ctrl+S can't set this aside.
    var isOnlyWhiteSpace: Bool { isWhole && letters.isEmpty && hasWhiteSpace }

    /// One letter more or less can move a row of a tall prompt out of sight or into it.
    func isSame(as other: Sight) -> Bool {
      if isWhole && other.isWhole || letters.isEmpty || other.letters.isEmpty { return letters == other.letters }
      let count = min(letters.count, other.letters.count)
      return letters.suffix(count) == other.letters.suffix(count)
    }

    func isShown(by prompt: ClaudePrompt) -> Bool { isSame(as: Sight(prompt)) }
  }
}

nonisolated extension SayMarks.Sight {
  init(_ prompt: ClaudePrompt) {
    letters = prompt.letters
    isWhole = prompt.isWhole
    hasWhiteSpace = prompt.showsWhiteSpace
  }
}
