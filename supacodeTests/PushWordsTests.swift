import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// A notification says what Claude Code itself reports to its terminal, as before file changes had a card. Nothing
/// Kage read from the file or worked out for the card reaches one.
@MainActor
struct PushWordsTests {
  @Test(arguments: ["approve Update: /Users/someone/project/a.txt", "approve Write: /Users/someone/project/a.txt", nil])
  func aPermissionIsToldInClaudesOwnWordsWithACardAndWithout(_ message: String?) throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let report = ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: message)
    let tab = ClaudeQuestionSamples.tab
    var without = PushJudge()
    let before = without.judge(report, of: tab) { false }
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    _ = try requests.ask(sample, from: FakeHookConnection())
    var with = PushJudge()
    #expect(with.judge(report, of: tab) { false } == before)
    let words = message.map { String($0.dropFirst("approve ".count)) }
    #expect(before == .changed(PushNews(kind: .permission, text: words)))
  }

  @Test func aPlanIsToldAsBeforeWithACardAndWithout() throws {
    let report = ProgramStatusReport(
      state: .blocked, kind: .permission, app: "claude-code", message: ClaudePlanSamples.words)
    let tab = ClaudeQuestionSamples.tab
    var without = PushJudge()
    #expect(without.judge(report, of: tab) { false } == .changed(PushNews(kind: .permission, text: "plan")))
    let requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { true })
    _ = try requests.ask(from: FakeHookConnection())
    var with = PushJudge()
    #expect(with.judge(report, of: tab) { false } == .changed(PushNews(kind: .permission, text: "plan")))
  }

  @Test func whatMakesNotificationsKnowsNothingOfRequests() throws {
    let folders = ["supacode/Features/DeviceAccess/Push", "ios/KageNotifications"]
    for folder in folders {
      let root = KageSources.root.appending(path: folder)
      let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
      let files = walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
      #expect(!files.isEmpty, "\(folder)")
      for file in files {
        let text = try String(contentsOf: file, encoding: .utf8)
        for name in [
          "ClaudeRequest", "ClaudeChange", "ClaudeFileChange", "ClaudeCommand", "ClaudePlan", "ClaudeWaits",
        ] {
          #expect(!text.contains(name), "\(file.lastPathComponent) names \(name)")
        }
      }
    }
  }
}
