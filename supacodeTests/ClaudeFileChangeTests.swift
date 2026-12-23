import CryptoKit
import Foundation
import Testing

@testable import supacode

/// scripts/claude-changes/cases.json, which scripts/check-claude-changes.sh holds against the diff Claude Code draws.
private nonisolated struct RecordedChange: Decodable, CustomTestStringConvertible, Sendable {
  struct Input: Decodable {
    var oldString: String?
    var newString: String?
    var replaceAll: Bool?
    var content: String?
  }

  struct Row: Decodable {
    var row: ClaudeFileChange.Row

    init(from decoder: any Decoder) throws {
      var values = try decoder.unkeyedContainer()
      let kind = try values.decode(String.self)
      let number = try values.decode(Int.self)
      switch kind {
      case "goes": row = .goes(number, try values.decode(String.self))
      case "comes": row = .comes(number, try values.decode(String.self))
      case "stays":
        row = .stays(before: number, after: try values.decode(Int.self), try values.decode(String.self))
      default: throw DecodingError.dataCorruptedError(in: values, debugDescription: kind)
      }
    }
  }

  var name: String
  var file: String
  var tool: String
  var before: String?
  var input: Input
  var after: String
  var kind: String
  var places: Int
  var lineCount: [Int]
  var lacksLastLineEnd: [Bool]
  var hunks: [[Row]]
  var stays: [[Int]]
  var blankDifferences: [[Int]]

  var testDescription: String { name }

  static let all: [RecordedChange] = {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    let file = KageSources.root.appending(path: "scripts/claude-changes/cases.json")
    return (try? decoder.decode([RecordedChange].self, from: Data(contentsOf: file))) ?? []
  }()

  func change(at place: String) throws -> ClaudeFileChange {
    ClaudeFileChange(
      place: place, kind: try #require(ClaudeFileChange.Kind(rawValue: kind)), places: places,
      lineCount: .init(before: lineCount[0], after: lineCount[1]),
      lacksLastLineEnd: .init(before: lacksLastLineEnd[0], after: lacksLastLineEnd[1]),
      hunks: hunks.map { $0.map(\.row) },
      stays: stays.map { ClaudeFileChange.Stay(before: $0[0]...$0[1], after: $0[2]...$0[3]) },
      blankDifferences: blankDifferences.map { ClaudeFileChange.BlankDifference(goes: $0[0], comes: $0[1]) },
      mark: before.map { Data(SHA256.hash(data: Data($0.utf8))) })
  }

  func outcome(in project: ClaudeChangeProject) throws -> ClaudeChangeProject.Outcome {
    let path = project.project + "/" + file
    if let before { try project.put(file, before) }
    if let content = input.content { return try project.write(path, content) }
    return try project.edit(
      path, try #require(input.oldString), try #require(input.newString), all: input.replaceAll ?? false)
  }
}

/// Makes the new file out of the old one and nothing but what the change says.
private nonisolated enum Applied {
  static func lines(_ text: String) -> [String] {
    var lines = text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
    if lines.last == "" { lines.removeLast() }
    return lines
  }

  static func bytes(_ change: ClaudeFileChange, to old: String) throws -> Data {
    let old = lines(old)
    var new = [String?](repeating: nil, count: change.lineCount.after)
    var used = [Int](repeating: 0, count: change.lineCount.before)
    try #require(old.count == used.count)
    for stay in change.stays {
      try #require(stay.before.count == stay.after.count)
      for (before, after) in zip(stay.before, stay.after) {
        used[before - 1] += 1
        #expect(new[after - 1] == nil)
        new[after - 1] = old[before - 1]
      }
    }
    for row in change.hunks.joined() {
      switch row {
      case .goes(let number, let text):
        used[number - 1] += 1
        #expect(Data(old[number - 1].utf8) == Data(text.utf8))
      case .comes(let number, let text):
        #expect(new[number - 1] == nil)
        new[number - 1] = text
      case .stays(let before, let after, let text):
        #expect(Data(old[before - 1].utf8) == Data(text.utf8))
        #expect(new[after - 1].map { Data($0.utf8) } == Data(text.utf8))
      }
    }
    #expect(used.allSatisfy { $0 == 1 })
    let joined = try new.map { try #require($0) }.joined(separator: "\n")
    return Data((joined + (new.isEmpty || change.lacksLastLineEnd.after ? "" : "\n")).utf8)
  }
}

nonisolated struct ClaudeFileChangeTests {
  /// Beside a line that stays because it is alike, the two sides of one difference end up apart.
  @Test func aDifferenceOfSpacesBesideAnAlikeLineIsNamed() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    typealias Difference = ClaudeFileChange.BlankDifference
    let path = try project.put("a.txt", "}  \n}\n")
    #expect(try project.write(path, "}\n}\n").get().blankDifferences == [Difference(goes: 1, comes: 2)])
    try project.put("a.txt", "a {\n  b {\n    c\n  }\n}\n")
    let nested = try project.write(path, "a {\n  b {\n    c\n    }\n  }\n").get()
    #expect(nested.blankDifferences == [Difference(goes: 5, comes: 4)])
    try project.put("a.txt", "x\n")
    #expect(try project.write(path, "y\n").get().blankDifferences == [])
    let between = (1...9).map { "\($0)\n" }.joined()
    try project.put("a.txt", "}  \n}\n" + between + "]  \n]\n")
    let twoHunks = try project.write(path, "}\n}\n" + between + "]\n]\n").get()
    #expect(twoHunks.hunks.count == 2)
    #expect(twoHunks.blankDifferences == [Difference(goes: 1, comes: 2), Difference(goes: 12, comes: 13)])
    try project.put("a.txt", "}\t\n}\n")
    #expect(try project.write(path, "}\n}\n").get().blankDifferences == [Difference(goes: 1, comes: 2)])
    try project.put("a.txt", "a\n  \n\n")
    #expect(try project.write(path, "a\n\n\n").get().blankDifferences == [Difference(goes: 2, comes: 3)])
  }

  @Test func theSetHoldsEveryCaseTheContractNames() {
    let names = RecordedChange.all.map(\.name)
    #expect(Set(names).count == names.count)
    #expect(
      Set(names).isSuperset(of: [
        "one place", "forty places", "a tab for spaces", "the last line end taken away", "dollar signs",
        "Markdown with spaces at a line end", "a new file", "an overwritten file, one line",
        "an overwritten file, most lines lost", "no last line end, changed there", "an empty file filled",
        "a file emptied", "spaces beside alike lines",
      ]))
  }

  @Test(arguments: RecordedChange.all)
  private func theChangeIsTheRecordedOne(_ recorded: RecordedChange) throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    let change = try recorded.outcome(in: project).get()
    let expected = try recorded.change(at: project.project + "/" + recorded.file)
    #expect(change == expected)
  }

  @Test(arguments: RecordedChange.all)
  private func theChangeMakesExactlyTheNewFile(_ recorded: RecordedChange) throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    let change = try recorded.outcome(in: project).get()
    #expect(try Applied.bytes(change, to: recorded.before ?? "") == Data(recorded.after.utf8))
  }

  @Test func aNewFileWithNothingInItIsAChangeWithoutLines() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    let change = try project.write(project.project + "/empty.txt", "").get()
    #expect(change.kind == .created)
    #expect(change.hunks.isEmpty && change.stays.isEmpty && change.mark == nil)
    #expect(change.lineCount == .init(before: 0, after: 0))
  }

  @Test func lettersThatLookAlikeButAreOtherBytesAreAChange() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    let path = try project.put("a.txt", "caf\u{E9}\n")
    let change = try project.write(path, "cafe\u{301}\n").get()
    #expect(change.lineCount == .init(before: 1, after: 1))
    #expect(change.stays.isEmpty)
    #expect(change.hunks.first?.count == 2)
    #expect(change.blankDifferences.isEmpty)
  }

  @Test func aHiddenCharacterAtTheStartOfALineIsKept() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    let path = try project.put("a.txt", "one\ntwo\n")
    let change = try project.edit(path, "two", "\u{FEFF}two").get()
    guard case .comes(2, let text)? = change.hunks.first?.last else {
      Issue.record("\(change.hunks)")
      return
    }
    #expect(Array(text.utf8) == [0xEF, 0xBB, 0xBF] + Array("two".utf8))
  }

  @Test func everyDifferenceOfSpacesAndTabsIsNamedAmongOtherChanges() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    let path = try project.put("a.txt", "a b\nc\n\nd\n")
    let change = try project.write(path, "new\na  b\nother\n\t\nd \n").get()
    #expect(
      change.blankDifferences == [.init(goes: 1, comes: 2), .init(goes: 3, comes: 4), .init(goes: 4, comes: 5)])
  }

  /// Every pair of short files of three kinds of lines, with and without a last line end.
  /// Of two lines of one hunk that differ only in spaces, one that goes and one that comes, at least one is in a pair.
  /// Lines of different hunks never are.
  @Test func noDifferenceOfSpacesIsLeftUnsaidInShortFiles() throws {
    let lines = ["x", "x ", " x", "}"]
    let one = lines.map { [$0] }
    let two = one.flatMap { first in lines.map { first + [$0] } }
    let farApart = two.map { [$0[0]] + (1...8).map(String.init) + [$0[1]] }
    let files = one + two + two.flatMap { first in lines.map { first + [$0] } } + farApart
    func isAlike(_ old: String, _ new: String) -> Bool {
      old != new && old.replacing(" ", with: "") == new.replacing(" ", with: "")
    }
    var (looked, hunks, unsaid, wrong) = (0, 0, 0, 0)
    for old in files {
      for new in files where old != new && (old.count > 3) == (new.count > 3) {
        let change = try ClaudeFileChange(
          place: "/a", old: Array((old.joined(separator: "\n") + "\n").utf8),
          new: Array((new.joined(separator: "\n") + "\n").utf8), places: nil)
        looked += 1
        hunks = max(hunks, change.hunks.count)
        let named = change.blankDifferences
        let (gone, come) = (Set(named.map(\.goes)), Set(named.map(\.comes)))
        var inOneHunk = 0
        for rows in change.hunks {
          let goes = Set(rows.compactMap { if case .goes(let number, _) = $0 { number } else { nil } })
          let comes = Set(rows.compactMap { if case .comes(let number, _) = $0 { number } else { nil } })
          inOneHunk += named.count { goes.contains($0.goes) && comes.contains($0.comes) }
          let left = comes.subtracting(come).map { new[$0 - 1] }
          if goes.subtracting(gone).contains(where: { line in left.contains { isAlike(old[line - 1], $0) } }) {
            unsaid += 1
          }
        }
        let isRight =
          inOneHunk == named.count && gone.count == named.count && come.count == named.count
          && named.allSatisfy { isAlike(old[$0.goes - 1], new[$0.comes - 1]) }
        if !isRight { wrong += 1 }
      }
    }
    #expect(looked == 84 * 83 + 16 * 15)
    #expect(hunks == 2)
    #expect(unsaid == 0)
    #expect(wrong == 0)
  }

  @Test func theChangeMakesTheNewFileForEveryPairOfShortFiles() throws {
    let project = try ClaudeChangeProject()
    defer { project.remove() }
    var bodies = [""]
    for _ in 0..<4 { bodies += bodies.suffix(from: 0).flatMap { body in ["a", "b", " a"].map { body + $0 + "\n" } } }
    let files = Set(bodies.filter { $0.count(where: { $0 == "\n" }) <= 3 }.flatMap { [$0, String($0.dropLast())] })
      .sorted()
    #expect(files.count > 60)
    for old in files {
      let path = try project.put("a.txt", old)
      for new in files where new != old {
        #expect(try Applied.bytes(project.write(path, new).get(), to: old) == Data(new.utf8), "\(old) \(new)")
      }
    }
  }

  @Test func noCommandWorksOutAChange() throws {
    let walker = try #require(
      FileManager.default.enumerator(at: KageSources.root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles))
    var looked = 0
    for case let file as URL in walker {
      if ["ThirdParty", "Tuist", "ios", "supacodeTests"].contains(file.lastPathComponent) { walker.skipDescendants() }
      let path = file.path(percentEncoded: false)
      guard file.pathExtension == "swift", path.contains("/supacode-cli/") || path.contains("Command") else { continue }
      looked += 1
      let text = try String(contentsOf: file, encoding: .utf8)
      #expect(!text.contains("ClaudeFileChange"), "\(path)")
    }
    #expect(looked > 30)
  }
}
