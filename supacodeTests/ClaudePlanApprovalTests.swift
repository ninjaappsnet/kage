import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// What becomes of a plan's file between the card and the tap, on real files.
nonisolated struct PlanMeanwhile: CustomTestStringConvertible, Sendable {
  var testDescription: String
  var happens: @Sendable (ClaudePlanFileSample) throws -> Void

  init(_ description: String, _ happens: @escaping @Sendable (ClaudePlanFileSample) throws -> Void) {
    (testDescription, self.happens) = (description, happens)
  }

  static func guarded(_ sample: ClaudePlanFileSample) -> String { sample.made.home + "/Documents" }

  private static func moveFolder(_ sample: ClaudePlanFileSample, to target: String) throws {
    try FileManager.default.moveItem(atPath: sample.folder, toPath: target)
    try FileManager.default.createSymbolicLink(atPath: sample.folder, withDestinationPath: target)
  }

  static let intoAGuardedFolder = Self("its folder became a link into a guarded folder") {
    try $0.made.scratch.makeDirectory("home/Documents")
    try moveFolder($0, to: guarded($0) + "/plans")
  }

  static let dropped: [Self] = [
    Self("one byte more") { try $0.put(ClaudePlanSamples.text + "\n") },
    Self("one byte less") { try $0.put(String(ClaudePlanSamples.text.dropLast())) },
    Self("as long, with another word") { try $0.put(ClaudePlanSamples.text.replacing("Read", with: "Send")) },
    Self("emptied") { try $0.put("") },
    Self("removed") { try FileManager.default.removeItem(atPath: $0.path) },
    Self("a link to the same text") {
      try FileManager.default.moveItem(atPath: $0.path, toPath: $0.folder + "/other.md")
      try FileManager.default.createSymbolicLink(atPath: $0.path, withDestinationPath: $0.folder + "/other.md")
    },
    Self("a named pipe") {
      try FileManager.default.removeItem(atPath: $0.path)
      try #require(mkfifo($0.path, 0o600) == 0)
    },
    Self("a folder") {
      try FileManager.default.removeItem(atPath: $0.path)
      try FileManager.default.createDirectory(atPath: $0.path, withIntermediateDirectories: false)
    },
    Self("no longer readable") { try #require(chmod($0.path, 0) == 0) },
    intoAGuardedFolder,
  ]

  static let same: [Self] = [
    Self("nothing") { _ in },
    Self("changed and changed back") {
      try $0.put("else")
      try $0.put(ClaudePlanSamples.text)
    },
    Self("its folder became a link to where it was moved") { try moveFolder($0, to: $0.made.home + "/plans") },
  ]
}

/// What Kage does with an approval of a plan. No Claude takes one here: every hook is made up.
@MainActor
struct ClaudePlanApprovalTests {
  private typealias Samples = ClaudeQuestionSamples

  private static let version = ClaudePlanFileSample.version

  @Test(arguments: ClaudeModeAfterPlan.allCases) func anApprovalIsHandedOverOnceWithItsMode(
    _ mode: ClaudeModeAfterPlan
  ) throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage(mode, tried: [Self.version])
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    #expect(kage.listed == [.offered(mode)])
    let approve = ClaudeRequestAnswer.approve(id, mode)
    #expect(kage.requests.answer(approve, tab: Samples.otherTab) == .closed)
    #expect(kage.answer(approve) == .sent)
    #expect(hook.answers == [approve])
    #expect(kage.answer(approve) == .sent)
    #expect(kage.answer(.approve(id, mode)) == .other)
    #expect(kage.answer(.sendBack(id)) == .other)
    #expect(hook.answers == [approve] && kage.listed.isEmpty)
  }

  @Test func onlyAnAnswerWithAModeApproves() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    for content in ClaudePlanTests.noAnswers {
      #expect(kage.answer(ClaudePlanTests.answer(content, to: id)) == .refused, "\(content)")
    }
    #expect(hook.answers.isEmpty && !hook.wasClosed && kage.listed == [.offered(.auto)])
  }

  /// The choice belongs to the card: the tap doesn't count for another one, and not later either.
  @Test(arguments: ClaudeModeAfterPlan.allCases, ClaudeModeAfterPlan.allCases)
  func aTapForAnotherModeThanTheChosenOneIsNeverHandedOver(
    _ shown: ClaudeModeAfterPlan, _ chosen: ClaudeModeAfterPlan
  ) throws {
    guard shown != chosen else { return }
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage(shown, tried: [Self.version])
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    kage.mode = chosen
    sample.asked.setValue([])
    let approve = ClaudeRequestAnswer.approve(id, shown)
    #expect(kage.answer(approve) == .otherMode)
    #expect(sample.asked.value.isEmpty, "the file was looked at for nothing")
    #expect(hook.answers.isEmpty && !hook.wasClosed)
    #expect(kage.listed == [.offered(chosen)])
    kage.mode = shown
    #expect(kage.answer(approve) == .otherMode, "a tap that was refused stays refused")
    #expect(hook.answers.isEmpty)
    let again = ClaudeRequestAnswer.approve(id, shown)
    #expect(kage.answer(again) == .sent)
    #expect(hook.answers == [again])
    #expect(kage.answer(approve) == .otherMode)
  }

  @Test(arguments: PlanMeanwhile.dropped) func anApprovalOfAnotherTextIsDropped(_ meanwhile: PlanMeanwhile) throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    try meanwhile.happens(sample)
    let approve = ClaudeRequestAnswer.approve(id)
    #expect(kage.answer(approve) == .changed)
    #expect(hook.answers.isEmpty && hook.wasClosed && kage.listed.isEmpty)
    #expect(kage.answer(approve) == .changed)
    #expect(kage.answer(.approve(id)) == .closed)
    #expect(kage.answer(.sendBack(id)) == .closed)
    #expect(hook.answers.isEmpty)
  }

  @Test(arguments: PlanMeanwhile.same) func anApprovalOfTheSameTextIsHandedOver(_ meanwhile: PlanMeanwhile) throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    try meanwhile.happens(sample)
    #expect(kage.answer(.approve(id)) == .sent)
    #expect(hook.answers.count == 1)
  }

  @Test(arguments: PlanMeanwhile.dropped) func sendingBackNeverLooksAtTheFile(_ meanwhile: PlanMeanwhile) throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    try meanwhile.happens(sample)
    sample.asked.setValue([])
    #expect(kage.answer(.sendBack(id)) == .sent)
    #expect(hook.answers.map(\.decision) == [ClaudePlanSamples.sentBack])
    #expect(sample.asked.value.isEmpty)
  }

  @Test func equalTextInOtherBytesIsAnotherText() throws {
    let (one, two) = ("caf\u{E9}\n", "cafe\u{301}\n")
    try #require(one == two)
    let sample = try ClaudePlanFileSample(one)
    defer { sample.remove() }
    #expect(sample.read(ClaudePlan(text: one), sample.path, nil)?.isAsShown() == true)
    #expect(sample.read(ClaudePlan(text: two), sample.path, nil) == nil)
  }

  @Test func theLastLookAsksNothingAtAGuardedPlace() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let id = try kage.ask(try sample.access(), from: FakeHookConnection())
    try PlanMeanwhile.intoAGuardedFolder.happens(sample)
    sample.asked.setValue([])
    #expect(kage.answer(.approve(id)) == .changed)
    let asked = sample.asked.value
    #expect(asked.contains(sample.folder), "it looked")
    #expect(!asked.contains { DeviceOpenFile.contains($0, in: PlanMeanwhile.guarded(sample)) }, "\(asked)")
  }

  /// Two plans of one message share one file and are open together.
  @Test func anApprovalClosesTheTabsOtherPlansAndNothingElse() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let (hook, second, elsewhere) = (FakeHookConnection(), FakeHookConnection(), FakeHookConnection())
    let (question, command) = (FakeHookConnection(), FakeHookConnection())
    let id = try kage.ask(try sample.access(), from: hook)
    let other = try kage.ask(try sample.access(), from: second)
    _ = try kage.ask(try sample.access(), tab: Samples.otherTab, from: elsewhere)
    let input = Samples.input(Samples.colour)
    #expect(kage.requests.ask(id: UUID(), tab: Samples.tab, input: input, from: question.connection))
    let sampleCommand = ClaudeCommandSamples.command
    #expect(kage.requests.ask(id: UUID(), tab: Samples.tab, command: sampleCommand, from: command.connection))
    #expect(kage.answer(.approve(id)) == .sent)
    #expect(second.wasClosed && second.answers.isEmpty)
    #expect(!elsewhere.wasClosed && !question.wasClosed && !command.wasClosed)
    #expect(kage.answer(.approve(other)) == .closed)
    #expect(second.answers.isEmpty)
  }

  @Test func sendingBackLeavesTheTabsOtherPlanOpen() throws {
    let kage = ApprovingKage()
    let second = FakeHookConnection()
    let id = try kage.ask(nil, from: FakeHookConnection())
    _ = try kage.ask(nil, from: second)
    #expect(kage.answer(.sendBack(id)) == .sent)
    #expect(!second.wasClosed && kage.listed.count == 1)
  }

  @Test func withTheApprovingSwitchOffNothingIsApproved() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    kage.mode = nil
    sample.asked.setValue([])
    #expect(kage.listed == [nil])
    #expect(kage.answer(.approve(id)) == .refused)
    #expect(hook.answers.isEmpty && !hook.wasClosed && sample.asked.value.isEmpty)
    #expect(kage.answer(.sendBack(id)) == .sent)
  }

  @Test func theUpperSwitchOffClosesThePlan() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    kage.sendsPlansBack = false
    #expect(!kage.requests.mayApprovePlans)
    #expect(kage.answer(.approve(id)) == .closed)
    #expect(hook.answers.isEmpty && hook.wasClosed)
  }

  @Test func aPlanKageCantLookAtIsApprovedOnTheMacOnly() throws {
    let kage = ApprovingKage()
    let hook = FakeHookConnection()
    let id = try kage.ask(nil, from: hook)
    #expect(kage.listed == [.onlyOnTheMac])
    #expect(kage.answer(.approve(id)) == .refused)
    #expect(hook.answers.isEmpty && !hook.wasClosed)
  }

  @Test func onlyAnAppThatAsksHearsOfApproving() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage()
    let id = try kage.ask(try sample.access(), from: FakeHookConnection())
    let today = [ClaudeRequest(id: id, plan: ClaudePlanSamples.plan)]
    #expect(kage.requests.list(tab: Samples.tab, withPlans: true) == today)
    #expect(kage.requests.list(tab: Samples.tab, withApprovals: true).isEmpty, "approvals alone list no plan")
  }

  @Test func aModeIsNoAnswerToAnythingButAPlan() throws {
    let change = try ClaudeChangeSample()
    defer { change.remove() }
    let kage = ApprovingKage()
    let hooks = (FakeHookConnection(), FakeHookConnection(), FakeHookConnection())
    let (question, command) = (UUID(), UUID())
    let input = Samples.input(Samples.colour)
    #expect(kage.requests.ask(id: question, tab: Samples.tab, input: input, from: hooks.0.connection))
    let sample = ClaudeCommandSamples.command
    #expect(kage.requests.ask(id: command, tab: Samples.tab, command: sample, from: hooks.1.connection))
    let file = try kage.requests.ask(change, from: hooks.2)
    for id in [question, command, file] { #expect(kage.answer(.approve(id)) == .refused) }
    #expect(hooks.0.answers.isEmpty && hooks.1.answers.isEmpty && hooks.2.answers.isEmpty)
  }
}
