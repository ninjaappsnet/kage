import Foundation

/// TCA cancels the effect before only once the new effect's own task runs, so what the old one has sent by then still
/// reaches the reducer.
enum ReplacedEffects {
  static let fix = "let the action name the effect that sent it, compare it in the reducer, then add the row"

  enum Standing {
    case toldApartBy(String)
    case noneUnderWay(brokenBy: String)
    case safeSide(String)
    case open(harm: String, status: String, decided: String)

    var isOpen: Bool { if case .open = self { true } else { false } }

    fileprivate var says: [String] {
      switch self {
      case .toldApartBy(let words), .noneUnderWay(let words), .safeSide(let words): [words]
      case .open(let harm, let status, let decided): [harm, status, decided]
      }
    }
  }

  struct Row {
    var file: String
    var id: String
    var places = 1
    var standing: Standing?
  }

  private struct Key: Hashable {
    var file: String
    var id: String
  }

  static func problems(in sources: [String: String], _ rows: [Row]) -> [String] {
    var found: [Key: Int] = [:]
    for (file, source) in sources {
      for id in ids(in: source) { found[Key(file: file, id: id), default: 0] += 1 }
    }
    var problems: [String] = []
    for row in rows {
      let (place, isThere) = ("\(row.file), \(row.id)", found.removeValue(forKey: Key(file: row.file, id: row.id)) ?? 0)
      if isThere < row.places { problems.append("\(place): \(row.places) in the table, \(isThere) in the app") }
      if isThere > row.places { problems.append("\(place): \(isThere) in the app, \(row.places) in the table: \(fix)") }
      let says = row.standing?.says.map(trimmed) ?? []
      if says.isEmpty || says.contains("") {
        problems.append("\(place): the row doesn't say why a late action does no harm: \(fix)")
      }
    }
    return problems + found.keys.map { "\($0.file), \($0.id) replaces the effect before it: \(fix)" }.sorted()
  }

  static func ids(in source: String) -> [String] {
    let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
    let code = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
    let replacing = code.ranges(of: /cancelInFlight\s*:/).map { call(around: $0.lowerBound, in: code) }
      .filter { $0["cancelInFlight"] != "false" }
    let limited = code.ranges(of: /\.(debounce|throttle)\s*\(/).map { arguments(from: $0.upperBound, in: code) }
    return (replacing + limited).map { $0["id"] ?? "no id" }
  }

  private static func call(around place: String.Index, in code: String) -> [String: String] {
    var (start, depth) = (place, 0)
    while start > code.startIndex {
      let before = code.index(before: start)
      if ")]}".contains(code[before]) { depth += 1 }
      if "([{".contains(code[before]) {
        if depth == 0 { break }
        depth -= 1
      }
      start = before
    }
    return arguments(from: start, in: code)
  }

  private static func arguments(from start: String.Index, in code: String) -> [String: String] {
    var (parts, depth) = ([""], 0)
    for letter in code[start...] {
      if "([{".contains(letter) { depth += 1 }
      if ")]}".contains(letter) {
        if depth == 0 { break }
        depth -= 1
      }
      if letter == ",", depth == 0 { parts.append("") } else { parts[parts.count - 1].append(letter) }
    }
    let labelled = parts.compactMap { part -> (String, String)? in
      guard let colon = part.firstIndex(of: ":") else { return nil }
      let (label, value) = (String(part[..<colon]), String(part[part.index(after: colon)...]))
      return (trimmed(label), trimmed(value))
    }
    return Dictionary(labelled) { first, _ in first }
  }

  private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
