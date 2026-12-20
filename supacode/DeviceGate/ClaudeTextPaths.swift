import Foundation

/// Finds the paths in a text of Claude, which is Markdown. Absolute paths and those below "~/" count anywhere,
/// relative ones only as inline code or a link.
nonisolated struct ClaudeTextPaths {
  private typealias Scalars = [Unicode.Scalar]

  private let text: Scalars
  private let isCut: Bool
  private let base: ClaudeNamedPath.Base
  private var names: [ClaudeNamedPath] = []
  private var known: Set<String> = []

  static func names(in text: String, isCut: Bool, _ base: ClaudeNamedPath.Base) -> [ClaudeNamedPath] {
    var paths = ClaudeTextPaths(text: Array(text.unicodeScalars), isCut: isCut, base: base)
    paths.readBlocks()
    return paths.names
  }

  private init(text: Scalars, isCut: Bool, base: ClaudeNamedPath.Base) {
    self.text = text
    self.isCut = isCut
    self.base = base
  }

  private var isFull: Bool { names.count >= ClaudeConversation.mostNames }

  private mutating func add(_ text: Scalars) {
    guard !isFull, let name = ClaudeNamedPath(String(String.UnicodeScalarView(text)), base),
      known.insert(name.path).inserted
    else { return }
    names.append(name)
  }
}

nonisolated extension ClaudeTextPaths {
  private mutating func readBlocks() {
    var fence: Fence?
    var paragraph: Range<Int>?
    var start = 0
    while start < text.count, !isFull {
      let end = text[start...].firstIndex { $0.isLineEnd } ?? text.count
      let line = trimmed(start..<end)
      if let open = fence {
        if open.isClosed(by: text[line]) { fence = nil } else { readFencedLine(line) }
      } else if let open = Fence(text[line]) {
        paragraph.map { readText($0) }
        paragraph = nil
        fence = open
      } else if line.isEmpty {
        paragraph.map { readText($0) }
        paragraph = nil
      } else {
        paragraph = (paragraph?.lowerBound ?? start)..<end
      }
      start = end + 1
    }
    paragraph.map { readText($0) }
  }

  /// In a block of code only a line that is nothing but a path names it. Anything else there is a command, a
  /// listing or source, in which a path is not something to look at.
  private mutating func readFencedLine(_ line: Range<Int>) {
    let path = text[line]
    guard !touchesCut(line.upperBound), path.startsLikeAPath, !path.contains(where: \.isSpace),
      !path.contains(where: \.isInAPattern)
    else { return }
    add(path.withoutLineNumber)
  }

  private func touchesCut(_ end: Int) -> Bool { isCut && end >= text.count }

  private func trimmed(_ range: Range<Int>) -> Range<Int> {
    var range = range
    while let first = range.first, text[first].isSpace { range = first + 1..<range.upperBound }
    while let last = range.last, text[last].isSpace { range = range.lowerBound..<last }
    return range
  }

  private struct Fence {
    private let mark: Unicode.Scalar
    private let length: Int

    init?(_ line: ArraySlice<Unicode.Scalar>) {
      guard let mark = line.first, mark == "`" || mark == "~" else { return nil }
      length = line.prefix { $0 == mark }.count
      guard length >= 3, mark == "~" || !line.dropFirst(length).contains("`") else { return nil }
      self.mark = mark
    }

    func isClosed(by line: ArraySlice<Unicode.Scalar>) -> Bool {
      line.count >= length && line.allSatisfy { $0 == mark }
    }
  }
}

nonisolated extension ClaudeTextPaths {
  private mutating func readText(_ range: Range<Int>) {
    let code = codeSpans(in: range)
    let links = linkEnds(in: range)
    var openBrackets = 0
    var index = range.lowerBound
    while index < range.upperBound, !isFull {
      let next = index + 1 < range.upperBound ? text[index + 1] : nil
      switch text[index] {
      case "\\" where next?.isPunctuation == true: index += 2
      case "`":
        let length = text[index..<range.upperBound].prefix { $0 == "`" }.count
        if let end = code[index] {
          readCode(index + length..<end)
          index = end + length
        } else if touchesCut(range.upperBound) {
          return
        } else {
          index += length
        }
      case "[":
        openBrackets += 1
        index += 1
      case "]" where next == "(" && openBrackets > 0:
        openBrackets -= 1
        if let end = links[index + 1] {
          readLink(index + 2..<end)
          index = end + 1
        } else if touchesCut(range.upperBound) {
          return
        } else {
          index += 2
        }
      default: index = readWord(at: index, in: range)
      }
    }
  }

  /// The start of each run of backticks that opens inline code, with the start of the run that closes it.
  private func codeSpans(in range: Range<Int>) -> [Int: Int] {
    var runs: [(start: Int, length: Int)] = []
    for index in range where text[index] == "`" {
      if let last = runs.last, last.start + last.length == index {
        runs[runs.count - 1].length += 1
      } else {
        runs.append((index, 1))
      }
    }
    var closing: [Int: Int] = [:]
    var spans: [Int: Int] = [:]
    for run in runs.reversed() {
      spans[run.start] = closing[run.length]
      closing[run.length] = run.start
    }
    return spans
  }

  /// Each "(" with the ")" on its line that closes it.
  private func linkEnds(in range: Range<Int>) -> [Int: Int] {
    var open: [Int] = []
    var ends: [Int: Int] = [:]
    for index in range {
      if index > range.lowerBound, text[index - 1] == "\\" { continue }
      switch text[index] {
      case "(": open.append(index)
      case ")": open.popLast().map { ends[$0] = index }
      case let mark where mark.isLineEnd: open = []
      default: break
      }
    }
    return ends
  }
}

nonisolated extension ClaudeTextPaths {
  private mutating func readCode(_ range: Range<Int>) {
    let content = trimmed(range)
    let code = text[content]
    let hasSpace = code.contains(where: \.isSpace)
    if code.startsLikeAPath, !hasSpace || !code.isCommand {
      if !code.contains(where: \.isInAPattern) { add(code.withoutEscapedSpaces.withoutLineNumber) }
    } else if code.isRelativePath, !hasSpace || !code.isCommand && code.isRelativePathWithSpaces {
      add(code.withoutEscapedSpaces.withoutLineNumber)
    } else {
      var index = content.lowerBound
      while index < content.upperBound, !isFull { index = readWord(at: index, in: content) }
    }
  }

  private mutating func readLink(_ range: Range<Int>) {
    var target = text[trimmed(range)]
    if target.first == "<", let end = target.firstIndex(of: ">") {
      target = target[(target.startIndex + 1)..<end]
    } else {
      target = target.withoutTitle
    }
    if let file = target.afterFileScheme { return addDecoded(file) }
    guard !target.hasScheme, !target.starts(with: "//".unicodeScalars) else { return }
    let path = target.withoutFragment
    guard path.startsLikeAPath && !path.contains(where: \.isInAPattern) || path.isRelativePath else { return }
    addDecoded(path)
  }

  private mutating func addDecoded(_ path: ArraySlice<Unicode.Scalar>) {
    let written = String(String.UnicodeScalarView(path.withoutLineNumber))
    add(Array((written.removingPercentEncoding ?? written).unicodeScalars))
  }

  /// Reads a path or an address that starts at the index, and returns where to go on.
  private mutating func readWord(at index: Int, in range: Range<Int>) -> Int {
    let rest = text[index..<range.upperBound]
    if rest.starts(with: "://".unicodeScalars) { return endOfAddress(from: index, in: range) }
    guard isStart(index, in: range) else { return index + 1 }
    if let file = rest.afterFileScheme {
      let word = word(at: file.startIndex, in: range)
      if let path = word.path, !touchesCut(word.end) { addDecoded(path[...]) }
      return word.end
    }
    if rest.lowercasedStarts(with: "file://") { return endOfAddress(from: index, in: range) }
    guard rest.startsLikeAPath else { return index + 1 }
    let word = word(at: index, in: range)
    if let path = word.path, !touchesCut(word.end) { add(path.withoutLineNumber) }
    return word.end
  }

  private func endOfAddress(from index: Int, in range: Range<Int>) -> Int {
    text[index..<range.upperBound].firstIndex { $0.isSpace || "<>\"|`".unicodeScalars.contains($0) }
      ?? range.upperBound
  }

  private func isStart(_ index: Int, in range: Range<Int>) -> Bool {
    guard index > range.lowerBound else { return true }
    let before = text[index - 1]
    if before == "_" { return index - 1 == range.lowerBound || !text[index - 2].properties.isAlphabetic }
    return before.canComeBeforeAPath
  }

  /// The path that starts at the index up to where prose goes on, or nil when it turns out to be a pattern.
  private func word(at start: Int, in range: Range<Int>) -> (path: Scalars?, end: Int) {
    let before = start > range.lowerBound ? text[start - 1] : nil
    var path: Scalars = []
    var open = 0
    var index = start
    while index < range.upperBound {
      let scalar = text[index]
      let next = index + 1 < range.upperBound ? text[index + 1] : nil
      if scalar == "\\", let next, next == " " || next.isPunctuation {
        path.append(next)
        index += 2
        continue
      }
      if scalar.endsAPath || scalar == "*" && before == "*" {
        if scalar == "<", path.last == "/" { return (nil, endOfAddress(from: index + 1, in: range)) }
        break
      }
      if scalar.isInAPattern || ClaudeNamedPath.isNeverInAPath(scalar) {
        return (nil, endOfAddress(from: index, in: range))
      }
      if "([".unicodeScalars.contains(scalar) { open += 1 }
      if ")]".unicodeScalars.contains(scalar) {
        if open == 0 { break }
        open -= 1
      }
      path.append(scalar)
      index += 1
    }
    return (path.withoutTrailingPunctuation(isItalic: before == "_"), max(index, start + 1))
  }
}

nonisolated extension Unicode.Scalar {
  fileprivate var isLineEnd: Bool { self == "\n" || self == "\r" || self == "\u{2028}" || self == "\u{2029}" }
  fileprivate var isSpace: Bool { properties.isWhitespace }
  fileprivate var isDigit: Bool { ("0"..."9").contains(self) }
  fileprivate var isPunctuation: Bool {
    isASCII && value > 32 && value < 127 && !isDigit && !properties.isAlphabetic
  }

  fileprivate var isInAPattern: Bool { "*<>{|".unicodeScalars.contains(self) }

  fileprivate var endsAPath: Bool {
    isSpace || "\"'`|<>“”‘’«»„、。〈〉《》「」『』【】（），：；！？".unicodeScalars.contains(self)
  }

  fileprivate var canComeBeforeAPath: Bool {
    if isSpace || "([{<\"'`*|:=,;>".unicodeScalars.contains(self) { return true }
    guard !isASCII else { return false }
    return value >= 0x2E80 || !properties.isAlphabetic && properties.generalCategory != .nonspacingMark
  }
}

nonisolated extension RandomAccessCollection
where Element == Unicode.Scalar, SubSequence == ArraySlice<Unicode.Scalar> {
  fileprivate var startsLikeAPath: Bool {
    if starts(with: "~/".unicodeScalars) { return true }
    return first == "/" && dropFirst().first.map { $0 != "/" } ?? false
  }

  fileprivate var string: String { String(String.UnicodeScalarView(self)) }

  fileprivate func lowercasedStarts(with prefix: String) -> Bool {
    self.prefix(prefix.unicodeScalars.count).string.lowercased() == prefix
  }

  /// The path of a file address, which begins with its slash.
  fileprivate var afterFileScheme: ArraySlice<Unicode.Scalar>? {
    guard lowercasedStarts(with: "file://") else { return nil }
    var rest = dropFirst(7)
    if rest.lowercasedStarts(with: "localhost") { rest = rest.dropFirst(9) }
    return rest.startsLikeAPath && rest.first == "/" ? rest : nil
  }

  fileprivate var hasScheme: Bool {
    guard let colon = firstIndex(of: ":"), first?.isASCII == true, first?.properties.isAlphabetic == true else {
      return false
    }
    return self[..<colon].allSatisfy {
      $0.isASCII && ($0.properties.isAlphabetic || $0.isDigit || $0 == "+" || $0 == "-")
    }
  }

  /// Whether it reads as a program with arguments rather than one path with spaces in it.
  fileprivate var isCommand: Bool {
    let words = split(whereSeparator: \.isSpace).dropFirst()
    return words.contains { word in
      word.startsLikeAPath || word.count > 1 && word.first == "-"
        || word.first.map { "|&;<>$\"'".unicodeScalars.contains($0) } == true
    }
  }

  fileprivate var isRelativePath: Bool {
    let path = withoutLineNumber
    guard let first = path.first, !"/~-@$#=+!%&?:".unicodeScalars.contains(first),
      !path.contains(where: { $0.isInAPattern || "}\"'`$;,=?".unicodeScalars.contains($0) || $0.isLineEnd }),
      !path.contains(":"), !path.suffix(2).elementsEqual("()".unicodeScalars)
    else { return false }
    return path.contains("/") || path.hasKnownExtension
  }

  fileprivate var isRelativePathWithSpaces: Bool {
    prefix { !$0.isSpace }.contains("/") && withoutLineNumber.hasKnownExtension
  }

  fileprivate var hasKnownExtension: Bool {
    guard let name = split(separator: "/").last, let dot = name.lastIndex(of: "."), dot > name.startIndex else {
      return false
    }
    return ClaudeTextPaths.fileExtensions.contains(name[(dot + 1)...].string.lowercased())
  }

  fileprivate var withoutTitle: ArraySlice<Unicode.Scalar> {
    guard let quote = last, quote == "\"" || quote == "'",
      let start = dropLast().lastIndex(of: quote), start > startIndex, self[index(start, offsetBy: -1)].isSpace
    else { return self[...] }
    let path = self[..<start]
    return path.prefix(path.count - path.reversed().prefix(while: \.isSpace).count)
  }

  /// Drops "#part" after a file. A "#" without an extension before it is taken as part of the name.
  fileprivate var withoutFragment: ArraySlice<Unicode.Scalar> {
    guard let mark = lastIndex(of: "#"), self[..<mark].hasKnownExtension || self[..<mark].isEmpty else {
      return self[...]
    }
    return self[..<mark]
  }

  fileprivate var withoutEscapedSpaces: [Unicode.Scalar] {
    var path: [Unicode.Scalar] = []
    for scalar in self {
      if scalar == " ", path.last == "\\" { path.removeLast() }
      path.append(scalar)
    }
    return path
  }

  /// Drops ":12", ":12:3", ":12-20", "#L12" and "#L12-L20" from the end.
  fileprivate var withoutLineNumber: [Unicode.Scalar] {
    var path = Array(self)
    if let mark = path.lastIndex(of: "#"), path.count > mark + 2, path[mark + 1] == "L", path[mark + 2].isDigit,
      path[(mark + 1)...].allSatisfy({ $0.isDigit || "LC-".unicodeScalars.contains($0) })
    {
      path.removeSubrange(mark...)
    }
    for _ in 0..<2 {
      let digits = path.reversed().prefix { $0.isDigit || $0 == "-" }.count
      let colon = path.count - digits - 1
      guard digits > 0, colon > 0, path[colon] == ":", path[colon + 1].isDigit else { break }
      path.removeSubrange(colon...)
    }
    return path
  }

  fileprivate func withoutTrailingPunctuation(isItalic: Bool) -> [Unicode.Scalar] {
    var path = Array(self)
    while let last = path.last {
      let isMark = ".,;:!?…([&".unicodeScalars.contains(last) || isItalic && last == "_"
      let name = path.reversed().prefix { $0 != "/" }
      let leadsUp = name.count <= 2 && name.allSatisfy { $0 == "." }
      guard isMark, !leadsUp else { break }
      path.removeLast()
    }
    return path
  }
}

nonisolated extension ClaudeTextPaths {
  fileprivate static let fileExtensions: Set<String> = Set(
    """
    3gp aac adoc aiff app applescript astro avif bash bat bib bin bmp bz2 c cc cfg cjs clj cmake conf cpp cr cs css \
    csv cxx dart db diff dmg doc docx dot ejs el entitlements eps erb ex exs fish flac fs gif go gql gradle graphql \
    gz h hbs heic heif hpp hrl hs htm html icns ico ics ini ipa ipynb jar java jpeg jpg js json json5 jsonc jsonl \
    jsx kt kts less lock log lua m m4a m4v map md mdx metal mjs mk mm mobileconfig mobileprovision mov mp3 mp4 mts \
    ndjson nib nim numbers ogg otf pages patch pbxproj pdf php pkg pl plist pkl png podspec pot po ppt pptx prisma \
    proto ps1 psd py pyi r rar rb res resolved rs rst rtf sass scala scss sh sln sql sqlite srt storyboard strings \
    stringsdict sub svelte svg swift tar tcl tex tf tgz tif tiff toml trace ts tsv tsx ttf txt usdz vtt vue wasm \
    wav webm webmanifest webp woff woff2 xcassets xcconfig xcprivacy xcresult xcscheme xcstrings xcworkspace xhtml \
    xib xls xlsx xml xsl yaml yml zig zip zsh
    """.split(separator: " ").map(String.init))
}
