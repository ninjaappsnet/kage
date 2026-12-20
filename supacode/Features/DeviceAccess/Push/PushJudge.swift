import Foundation
import SupacodeSettingsShared

nonisolated struct PushNews: Hashable, Sendable {
  var kind: DevicePushKind
  var text: String?
}

/// Tells Claude's news from everything else its terminal reports. It remembers nothing over a restart: Claude
/// reports a state once, and a question asked again in the same words has to be news.
nonisolated struct PushJudge: Hashable, Sendable {
  nonisolated enum Verdict: Equatable, Sendable {
    case nothing
    /// What the tab said before is over.
    case changed(PushNews?)
  }

  nonisolated struct WholeReport: Hashable, Sendable {
    var state: ProgramStatusReport.State
    var kind: ProgramStatusReport.Kind?
    var message: String?

    static let quiet = WholeReport(state: .idle)
  }

  private var seen: [UUID: WholeReport] = [:]

  mutating func judge(_ report: ProgramStatusReport, of tab: UUID, isOnScreen: () -> Bool) -> Verdict {
    guard report.isRoot, report.state == .clear || report.agent == .claude else { return .nothing }
    let news = Self.news(in: report)
    let wholeReport =
      news == nil ? .quiet : WholeReport(state: report.state, kind: report.kind, message: report.message)
    guard seen.updateValue(wholeReport, forKey: tab) != wholeReport else { return .nothing }
    return .changed(news != nil && isOnScreen() ? nil : news)
  }

  mutating func promptReturned(in tab: UUID) -> Verdict {
    guard let before = seen.updateValue(.quiet, forKey: tab), before != .quiet else { return .nothing }
    return .changed(nil)
  }

  private static func news(in report: ProgramStatusReport) -> PushNews? {
    switch (report.state, report.kind) {
    case (.blocked, .question): PushNews(kind: .question, text: words(report.message, after: "answer: "))
    case (.blocked, .permission): PushNews(kind: .permission, text: words(report.message, after: "approve "))
    case (.done, _): PushNews(kind: .finished)
    case (.error, _): PushNews(kind: .failed, text: words(report.message, after: ""))
    case (.blocked, _), (.idle, _), (.working, _), (.clear, _): nil
    }
  }

  private static func words(_ message: String?, after prefix: String) -> String? {
    guard let message else { return nil }
    let text = message.trimmingPrefix(prefix).trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }
}
