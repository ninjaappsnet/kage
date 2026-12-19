import Foundation

/// Kage's hooks report a tool with OSC 3008 before its question opens, Claude Code its own question with OSC 7501
/// right before it shows. Claude reports only when a terminal answered it as it started.
nonisolated struct ClaudeReports: Sendable {
  private static let start = Data("\u{1B}]".utf8)
  private static let longest = 4096

  private(set) var last: ContinuousClock.Instant?
  private var unfinished = Data()

  mutating func read(_ output: Data, at now: ContinuousClock.Instant) {
    let printed = unfinished + output
    var rest = printed[...]
    while let start = rest.range(of: Self.start) {
      let report = rest[start.upperBound...]
      guard let end = report.firstIndex(where: { $0 == 0x07 || $0 == 0x1B }) else {
        unfinished = report.count > Self.longest ? Data() : Data(rest[start.lowerBound...])
        return
      }
      if Self.announcesAQuestion(report[..<end]) { last = now }
      rest = rest[end...]
    }
    unfinished = Data(rest.suffix(1))
  }

  private static func announcesAQuestion(_ report: Data) -> Bool {
    guard let text = String(bytes: report, encoding: .utf8) else { return false }
    if text.hasPrefix("7501;") { return text.dropFirst("7501;".count).split(separator: ":").contains("state=blocked") }
    let fields = text.split(separator: ";")
    return fields.starts(with: ["3008", "start=claude"])
      && (fields.contains("event=busy") || fields.contains("event=awaiting_input"))
  }
}
