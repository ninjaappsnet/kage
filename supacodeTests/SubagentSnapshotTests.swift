import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

/// What a paired device is told of a tab's subagents, and that nobody else is.
@MainActor
@Suite(.serialized)
struct SubagentSnapshotTests {
  private static let busy = #""subagents":"#

  // MARK: - The number and the descriptions.

  @Test func allAreCountedAndTheThreeThatRunLongestAreDescribed() {
    let told = DeviceSubagents(["first", nil, "second", "third", "fourth"])
    #expect(told.count == 5)
    #expect(told.descriptions == ["first", "second", "third"])
  }

  @Test func aDescriptionOf192BytesStaysWhole() {
    let whole = String(repeating: "a", count: 192)
    #expect(DeviceSubagents([whole]).descriptions == [whole])
  }

  private nonisolated struct Cut: Sendable {
    var letters: Int
    var end: String
    var kept: String
  }

  private nonisolated static let family = "👩‍👩‍👧‍👦"

  private nonisolated static let cuts: [Cut] = [
    Cut(letters: 193, end: "", kept: String(repeating: "a", count: 189)),
    Cut(letters: 188, end: "ééaaa", kept: String(repeating: "a", count: 188)),
    Cut(letters: 187, end: "ééaaa", kept: String(repeating: "a", count: 187) + "é"),
    Cut(letters: 180, end: family, kept: String(repeating: "a", count: 180)),
    Cut(letters: 0, end: String(repeating: family, count: 8), kept: String(repeating: family, count: 7)),
  ]

  @Test(arguments: cuts) private func aLongerOneIsCutAtAWholeCharacterAndSaysSo(_ cut: Cut) throws {
    let long = String(repeating: "a", count: cut.letters) + cut.end
    #expect(long.utf8.count > 192)
    let told = try #require(DeviceSubagents([long]).descriptions.first)
    #expect(told == cut.kept + "…")
    #expect(told.utf8.count <= 192)
  }

  // MARK: - What Kage answers.

  @Test(.dependencies, .timeLimit(.minutes(1))) func onlyTheGatesQuestionIsAnsweredWithThem() async throws {
    let mac = await SubagentMac()
    await mac.sayAndHear(.claude(.idle), .claude(.working), .subagent("made-up-id", "walk the walls"))
    let asked = try await mac.snapshot(DeviceSubagents.question)
    #expect(try SubagentMac.tab(in: asked).subagents == DeviceSubagents(["walk the walls"]))
    for params in [[:], ["subagents": "yes"], ["timeout": "30"]] {
      let json = try await mac.snapshot(params)
      #expect(!json.contains("walk the walls") && !json.contains(Self.busy), "\(params)")
    }
  }

  @Test(.dependencies, .timeLimit(.minutes(1))) func noneIsNotTheSameAsNotKnowing() async throws {
    let mac = await SubagentMac()
    await mac.sayAndHear(.claude(.working), .subagent("a", "walk the walls"))
    let unknown = try await mac.snapshot(DeviceSubagents.question)
    #expect(!unknown.contains(Self.busy))
    await mac.sayAndHear(.subagentCleared("a"), .claude(.done))
    let none = try await mac.snapshot(DeviceSubagents.question)
    #expect(try SubagentMac.tab(in: none).subagents == DeviceSubagents([]))
    #expect(none.contains(#""subagents":{"count":0,"descriptions":[]}"#))
  }

  @Test(.dependencies, .timeLimit(.minutes(1))) func nothingElseOfAReportIsTold() async throws {
    let mac = await SubagentMac()
    let message = "made-up-message"
    await mac.sayAndHear(
      .claude(.idle), .claude(.working, nil, message),
      ProgramStatusReport(
        state: .working, id: "made-up-id", app: "claude-code", title: "walk the walls", message: message))
    let json = try await mac.snapshot(DeviceSubagents.question)
    #expect(json.contains(#""subagents":{"count":1,"descriptions":["walk the walls"]}"#))
    #expect(!json.contains(message) && !json.contains("made-up-id"))
  }

  // MARK: - What the gate asks.

  private nonisolated static let told = DeviceSubagents(["walk the walls"])

  private nonisolated static let otherRequests: [String] =
    DeviceGateViewTests.changes.filter { !$0.hasPrefix("image") && !$0.hasPrefix("attach") }
    + ["watch", "chat", "requests", "say", "answer"].map { "\($0) \(DeviceGateHost.session)" } + ["files"]

  private static func gate() throws -> DeviceGateHost {
    let host = try DeviceGateHost()
    host.listed.withValue { $0.repositories[0].worktrees[0].tabs[0].subagents = Self.told }
    return host
  }

  @Test(.timeLimit(.minutes(2)), arguments: DeviceAccess.allCases)
  func aPairedDevicesSnapshotHasThem(_ access: DeviceAccess) async throws {
    let host = try Self.gate()
    defer { host.shutdown() }
    let run = try await host.gate("kage1 snapshot", as: host.addDevice(), access)
    #expect(run.status == 0, "\(run.error)")
    #expect(host.snapshotQuestions.value == [DeviceSubagents.question])
    #expect(try SubagentMac.tab(in: run.output).subagents == Self.told)
    #expect(try host.logEntries().last?.action == "snapshot")
    #expect(try !host.logText().contains("walk"))
  }

  @Test(.timeLimit(.minutes(2)), arguments: otherRequests)
  func noOtherRequestAsksForThem(_ command: String) async throws {
    let host = try Self.gate()
    defer { host.shutdown() }
    _ = try await host.gate("kage1 " + command, as: host.addDevice(), .typing)
    #expect(!host.snapshotQuestions.value.isEmpty)
    #expect(host.snapshotQuestions.value.allSatisfy { $0["subagents"] == nil }, "\(host.snapshotQuestions.value)")
  }

  @Test(.timeLimit(.minutes(2))) func aDeviceThatIsNotPairedGetsNothing() async throws {
    let host = try Self.gate()
    defer { host.shutdown() }
    try host.addDevice()
    let run = try await host.gate("kage1 snapshot", deviceID: UUID(), .view)
    #expect(run.status != 0 && run.output.isEmpty)
    #expect(host.snapshotQuestions.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2))) func theCommandAnotherMacRunsNeverAsksForThem() async throws {
    let host = try Self.gate()
    defer { host.shutdown() }
    let run = try await host.kage(["host", "snapshot"])
    #expect(run.status == 0, "\(run.error)")
    #expect(host.snapshotQuestions.value.count == 1)
    #expect(host.snapshotQuestions.value.allSatisfy { $0["subagents"] == nil })
  }

  // MARK: - The app of build 4.

  @Test func theAppOfBuild4ReadsItAsBefore() throws {
    var snapshot = DeviceGateHost.snapshot(project: "/tmp/subagents")
    snapshot.repositories[0].worktrees[0].tabs[0].agents = [
      HostSnapshot.Agent(kind: "claude", activity: "busy", processID: 4711)
    ]
    let before = try MacSnapshot.decode(Data(HostSnapshotBuilder.encodeJSON(snapshot).utf8))
    #expect(before.repositories.first?.worktrees.first?.tabs.first?.agents.first?.activity == .busy)
    for told in [DeviceSubagents([]), DeviceSubagents(["a", nil, "b", "c", "d"])] {
      snapshot.repositories[0].worktrees[0].tabs[0].subagents = told
      let json = try HostSnapshotBuilder.encodeJSON(snapshot)
      #expect(json.contains(Self.busy))
      #expect(try MacSnapshot.decode(Data(json.utf8)) == before)
    }
  }
}
