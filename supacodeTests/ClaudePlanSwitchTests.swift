import AppKit
import Combine
import ComposableArchitecture
import CryptoKit
import Foundation
import Sharing
import SwiftUI
import Testing

@testable import supacode

@MainActor
struct ClaudePlanSwitchTests {
  private typealias Samples = ClaudeQuestionSamples

  private struct Hooks: Decodable {
    struct Entry: Decodable { var matcher: String }
    var hooks: [String: [Entry]]
  }

  /// hooks.json of Kage 2.7.0 for every setting of its three switches (1 questions, 2 commands, 4 changes): the sums of
  /// the files the code of tag v2.7.0 wrote. With all three off it left no file.
  private static let filesOfTwoSeven: [Int: String] = [
    1: "4b8a26892672386662d17571721ba6163d7a4a27096bc0efd1350c4ee5bee852",
    2: "95f57d3b1a7195aa5fd7d4b8f7dd11a9f0fdb2d3a607354e8115fae156217960",
    3: "5bda1c50c86d14128ce10bf668b020a48107d2047f3b8e43983fb44cc3126346",
    4: "06ff7032e656b4e1278504765a85d0b5fd8449bda1395200dff3b550787b4945",
    5: "982edfac75a1ca134ed435dd656a043217869c44a8a5389746cae1b2e3ae4409",
    6: "8c51e4387f66ec27b57b96c10fb9997d8d31a10fb730fc9d71c0153d5e4e0e10",
    7: "5e1072d5c6536d9953dc25ad5e418c18d941df513014fd90a80badbbf783dbe6",
  ]

  private static func file(_ folder: ClaudeAnswersFolder) -> URL {
    folder.root.appending(path: "hooks/hooks.json", directoryHint: .notDirectory)
  }

  private static func hookedTools(in folder: ClaudeAnswersFolder) throws -> [String]? {
    guard FileManager.default.fileExists(atPath: file(folder).path(percentEncoded: false)) else { return nil }
    return try JSONDecoder().decode(Hooks.self, from: Data(contentsOf: file(folder))).hooks["PermissionRequest"]?
      .map(\.matcher)
  }

  private static func follow(_ folder: ClaudeAnswersFolder, _ switches: Int, plans: Bool) throws {
    try folder.follow(
      isOn: switches & 1 != 0, allowsCommands: switches & 2 != 0, allowsChanges: switches & 4 != 0,
      sendsPlansBack: plans)
  }

  @Test(arguments: 0..<8) func withPlansOffTheHookFileIsTheOneOfTwoSeven(_ switches: Int) throws {
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder()
    try Self.follow(folder, 7, plans: true)
    try #require(Self.hookedTools(in: folder)?.contains("ExitPlanMode") == true)
    try Self.follow(folder, switches, plans: false)
    guard let expected = Self.filesOfTwoSeven[switches] else {
      #expect(try place.names() == [".claude-plugin/plugin.json", "bin/supacode"])
      return
    }
    let sum = SHA256.hash(data: try Data(contentsOf: Self.file(folder)))
    #expect(sum.map { String(format: "%02x", $0) }.joined() == expected)
  }

  @Test(arguments: 0..<8) func withPlansOnThePlansToolIsNamedBesideTheOthers(_ switches: Int) throws {
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder()
    try Self.follow(folder, switches, plans: false)
    let others = try Self.hookedTools(in: folder) ?? []
    #expect(!others.contains("ExitPlanMode"))
    try Self.follow(folder, switches, plans: true)
    #expect(try Self.hookedTools(in: folder) == others + ["ExitPlanMode"])
    #expect(try place.names() == [".claude-plugin/plugin.json", "bin/supacode", "hooks/hooks.json"])
  }

  @Test func thePlansSwitchAloneGivesNewTerminalsTheFolder() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.sendsClaudesPlansBackFromDevices) var sends
      #expect(!sends)
      #expect(ClaudeAnswersPlugin.variables(isLocal: true, over: [:]).isEmpty)
      $sends.withLock { $0 = true }
      let set = ClaudeAnswersPlugin.variables(isLocal: true, over: [:])
      #expect(set[ClaudeAnswersPlugin.variable]?.hasSuffix(ClaudeAnswersPlugin.folder) == true)
      #expect(ClaudeAnswersPlugin.variables(isLocal: false, over: [:]).isEmpty)
    }
  }

  /// A terminal keeps the folder it was given, and a Claude started in it later reads the file as it is then.
  @Test(.timeLimit(.minutes(1))) func aTerminalOpenedUnderAnotherSwitchNamesPlansOnceTheyAreOn() async throws {
    let place = try TemporaryPlace()
    defer { place.remove() }
    let folder = try place.folder()
    try await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: { () async throws in
      @Shared(.answersClaudeFromDevices) var answers
      @Shared(.sendsClaudesPlansBackFromDevices) var sends
      $answers.withLock { $0 = true }
      let following = ClaudeAnswersFolderSync.followTheSwitches(in: folder)
      defer { following.cancel() }
      let terminal = ClaudeAnswersPlugin.variables(isLocal: true, over: [:])
      #expect(terminal[ClaudeAnswersPlugin.variable]?.hasSuffix(ClaudeAnswersPlugin.folder) == true)
      #expect(try Self.hookedTools(in: folder) == ["AskUserQuestion"])
      for (isOn, tools) in [(true, ["AskUserQuestion", "ExitPlanMode"]), (false, ["AskUserQuestion"])] {
        $sends.withLock { $0 = isOn }
        for _ in 0..<100 where try Self.hookedTools(in: folder) != tools { try await ClaudeHookBench.pause(0.05) }
        #expect(try Self.hookedTools(in: folder) == tools)
        #expect(ClaudeAnswersPlugin.variables(isLocal: true, over: [:]) == terminal)
      }
    }
  }

  @Test(arguments: 0..<16) func eachSwitchOpensItsOwnKindAlone(_ switches: Int) throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let isOn = (0..<4).map { switches & (1 << $0) != 0 }
    let requests = ClaudeRequests(
      isOn: { isOn[0] }, allowsCommands: { isOn[1] }, allowsChanges: { isOn[2] }, sendsPlansBack: { isOn[3] })
    let says = ClaudeRequestRuntime.owner(Samples.tab, requests, ClaudeWaits(), ownsTab: { _ in true })
    let words = ["mayAnswer", "mayAnswerCommands", "mayAnswerChanges", "mayAnswerPlans"]
    #expect(Set((says ?? [:]).keys) == Set(zip(words, isOn).filter(\.1).map(\.0)))
    let hook = FakeHookConnection().connection
    let (input, command) = (Samples.input(Samples.colour), ClaudeCommandSamples.command)
    #expect(requests.ask(id: UUID(), tab: Samples.tab, input: input, from: hook) == isOn[0])
    #expect(requests.ask(id: UUID(), tab: Samples.tab, command: command, from: hook) == isOn[1])
    #expect(requests.ask(id: UUID(), tab: Samples.tab, change: try sample.access(), from: hook) == isOn[2])
    #expect(requests.ask(id: UUID(), tab: Samples.tab, plan: ClaudePlanSamples.plan, from: hook) == isOn[3])
    let listed = requests.list(tab: Samples.tab, withCommands: true, withChanges: true, withPlans: true)
    #expect(listed.map { $0.plan != nil } == isOn.enumerated().filter(\.element).map { $0.offset == 3 })
  }

  /// The owner is told the wait only where a card can be missing for its size, as before for the other kinds.
  @Test(arguments: 1..<16) func theHookIsToldTheWaitOnlyForChangesAndPlans(_ switches: Int) {
    let isOn = (0..<4).map { switches & (1 << $0) != 0 }
    let requests = ClaudeRequests(
      isOn: { isOn[0] }, allowsCommands: { isOn[1] }, allowsChanges: { isOn[2] }, sendsPlansBack: { isOn[3] })
    let waits = ClaudeWaits()
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: ClaudePlanSamples.words),
      tab: Samples.tab)
    let says = ClaudeRequestRuntime.owner(Samples.tab, requests, waits, ownsTab: { _ in true })
    #expect((says?["wait"] != nil) == (isOn[2] || isOn[3]))
  }

  @Test func noPlanIsSentBackOnceTheSwitchIsOff() throws {
    var isOn = true
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true }, sendsPlansBack: { isOn })
    let (hook, other) = (FakeHookConnection(), FakeHookConnection())
    let id = try requests.ask(from: hook)
    let command = UUID()
    #expect(
      requests.ask(id: command, tab: Samples.tab, command: ClaudeCommandSamples.command, from: other.connection))
    isOn = false
    let answer = ClaudeRequestAnswer(request: id, tap: UUID(), decision: ClaudePlanSamples.sentBack)
    #expect(requests.answer(answer, tab: Samples.tab) == .closed)
    #expect(hook.answers.isEmpty && hook.wasClosed && !other.wasClosed)
    #expect(requests.list(tab: Samples.tab, withCommands: true, withPlans: true).map(\.id) == [command])
    isOn = true
    #expect(requests.answer(answer, tab: Samples.tab) == .closed)
    #expect(requests.list(tab: Samples.tab, withCommands: true, withPlans: true).map(\.id) == [command])
  }

  @Test func aPlanIsNotListedOnceTheSwitchIsOff() throws {
    var isOn = true
    let requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { isOn })
    let hook = FakeHookConnection()
    _ = try requests.ask(from: hook)
    isOn = false
    #expect(requests.list(tab: Samples.tab, withPlans: true).isEmpty && hook.wasClosed)
  }

  /// Every switch says its value as soon as Kage follows it, and Kage hears that late: a first "off" of another switch
  /// could close what the switch under test should have closed. With all four on there is none.
  private static func withEverySwitchOn(_ body: (ClaudeRequests) async throws -> Void) async throws {
    try await withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: { () async throws in
      @Shared(.answersClaudeFromDevices) var answers
      @Shared(.allowsClaudesCommandsFromDevices) var commands
      @Shared(.allowsClaudesChangesFromDevices) var changes
      @Shared(.sendsClaudesPlansBackFromDevices) var plans
      for isOn in [$answers, $commands, $changes, $plans] { isOn.withLock { $0 = true } }
      try await body(ClaudeRequests.followingTheSwitches())
    }
  }

  /// Kage hears of a switch on the main queue, one word after the other. This returns after every word said before.
  private static func kageHeardOfTheSwitches() async {
    await withCheckedContinuation { heard in DispatchQueue.main.async { heard.resume() } }
  }

  @Test func turningPlansOffClosesOnlyPlansAtOnce() async throws {
    try await Self.withEverySwitchOn { requests in
      @Shared(.sendsClaudesPlansBackFromDevices) var sends
      let (hook, question, command) = (FakeHookConnection(), FakeHookConnection(), FakeHookConnection())
      _ = try requests.ask(from: hook)
      let input = Samples.input(Samples.colour)
      #expect(requests.ask(id: UUID(), tab: Samples.tab, input: input, from: question.connection))
      let sample = ClaudeCommandSamples.command
      #expect(requests.ask(id: UUID(), tab: Samples.tab, command: sample, from: command.connection))
      await Self.kageHeardOfTheSwitches()
      #expect(!hook.wasClosed)
      $sends.withLock { $0 = false }
      await Self.kageHeardOfTheSwitches()
      #expect(hook.wasClosed && !question.wasClosed && !command.wasClosed)
      #expect(!requests.mayAnswer(.plan) && requests.mayAnswer(.question) && requests.mayAnswer(.command))
      let plan = ClaudePlanSamples.plan
      #expect(!requests.ask(id: UUID(), tab: Samples.tab, plan: plan, from: hook.connection))
    }
  }

  @Test func turningCommandsOffLeavesThePlanOpen() async throws {
    try await Self.withEverySwitchOn { requests in
      @Shared(.allowsClaudesCommandsFromDevices) var allows
      let (plan, command) = (FakeHookConnection(), FakeHookConnection())
      let id = try requests.ask(from: plan)
      let sample = ClaudeCommandSamples.command
      #expect(requests.ask(id: UUID(), tab: Samples.tab, command: sample, from: command.connection))
      await Self.kageHeardOfTheSwitches()
      $allows.withLock { $0 = false }
      await Self.kageHeardOfTheSwitches()
      #expect(command.wasClosed && !plan.wasClosed)
      #expect(requests.list(tab: Samples.tab, withCommands: true, withPlans: true).map(\.id) == [id])
      let answer = ClaudeRequestAnswer(request: id, tap: UUID(), decision: ClaudePlanSamples.sentBack)
      #expect(requests.answer(answer, tab: Samples.tab) == .sent)
      #expect(plan.answers == [answer])
    }
  }

  /// Nothing lists or answers between the switch and the hook's end, because either would close the plan too.
  @Test(.timeLimit(.minutes(2))) func turningPlansOffEndsTheHookOfAnOpenPlanSilently() async throws {
    try await Self.withEverySwitchOn { requests in
      @Shared(.sendsClaudesPlansBackFromDevices) var sends
      let host = try DeviceGateHost()
      defer { host.shutdown() }
      (host.claudeRequests, host.claudeWaits) = (requests, ClaudeWaits())
      let message = try ClaudePlanSamples.message(try ClaudePlanSamples.input())
      let (hook, request) = try await PlanLeavesNoTraceTests.ask(message, on: host, requests, lifetime: 30)
      defer { hook.stop() }
      $sends.withLock { $0 = false }
      #expect(await !hook.waits { !hook.bytes.isEmpty })
      #expect(await hook.exitStatus() == 0)
      let answer = ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: ClaudePlanSamples.sentBack)
      #expect(requests.answer(answer, tab: Samples.tab) == .closed)
      #expect(requests.list(tab: Samples.tab, withPlans: true).isEmpty)
    }
  }

  @Test func theWordsInSettingsAreTheAgreedOnes() {
    #expect(ClaudePlansSettingsSection.name == "Send Claude's plans back from your devices")
    #expect(
      ClaudePlansSettingsSection.help
        == "Show Claude's finished plans in the Kage app, to send them back with your words there")
    let first = """
      When Claude has finished a plan and waits for your answer, the Kage app shows the whole plan. Send Back returns \
      it to Claude with your words, and Claude goes on with them. This switch never approves a plan: approving also \
      decides what Claude may do without asking, so it stays on this Mac or in the terminal, as before. Sending back \
      works only while typing is unlocked on the device. The prompt also stays in the terminal, and whichever answer \
      comes first counts.
      """
    let second = """
      This changes something on this Mac: in terminals you open from now on, /plan in Claude always uses plan mode \
      with a prompt at the end, never the plan sidebar. The same goes for Claude started from now on in a terminal \
      you opened while one of the switches above was on. A Claude that is already running stays as it is.
      """
    let off = """
      After you turn this off, no plan is sent to a device as a card. The conversation in the app still shows plans, \
      as before. A Claude started while this was on keeps plan mode for /plan until you start it again.
      """
    let tooLong = """
      Plans that are too long are answered on this Mac or in the terminal only: more than 400 lines or 32 KB, or more \
      than 64 KB in Claude's message to Kage. For these the app says that the plan is too long.
      """
    #expect(ClaudePlansSettingsSection.explanation == [first, second, off, tooLong])
    #expect(
      ClaudeAnswersSettingsSection.explanation.contains(
        "This switch is only about questions: commands, file changes and plans each have their own below"))
    #expect(!ClaudeChangesSettingsSection.explanation[2].contains("plans"))
  }

  @Test func theLimitsInSettingsAreTheOnesInTheCode() throws {
    let kilobyte = 1024
    #expect(
      ClaudePlansSettingsSection.explanation.last?.contains(
        """
        more than \(ClaudePlan.mostLines) lines or \(ClaudePlan.longest / kilobyte) KB, or more than \
        \(ClaudeRequestQuery.mostBytes / kilobyte) KB in Claude's message to Kage
        """) == true)
    let source = try String(
      contentsOf: KageSources.root.appending(
        path: "supacode/Features/ClaudeRequests/ClaudePlansSettingsSection.swift"), encoding: .utf8)
    for number in ["400", "32 KB", "64 KB"] { #expect(!source.contains(number), "\(number) is written out") }
  }

  @Test func theSwitchIsTheLastOfFourAndTurnsPlansOnAndOff() throws {
    let source = try String(
      contentsOf: KageSources.root.appending(path: "supacode/Features/DeviceAccess/Views/DeviceSettingsView.swift"),
      encoding: .utf8)
    let sections = ["ClaudeAnswers", "ClaudeCommands", "ClaudeChanges", "ClaudePlans"].map {
      source.range(of: $0 + "SettingsSection()")?.lowerBound
    }
    let places = sections.compactMap(\.self)
    #expect(places.count == 4 && places == places.sorted())
    try withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.sendsClaudesPlansBackFromDevices) var isOn
      @Shared(.answersClaudeFromDevices) var answers
      let host = NSHostingView(rootView: Form { ClaudePlansSettingsSection() }.formStyle(.grouped))
      host.frame = NSRect(x: 0, y: 0, width: 600, height: 600)
      host.layoutSubtreeIfNeeded()
      let shown = try #require(Self.switches(in: host).first)
      #expect(Self.switches(in: host).count == 1 && shown.state == .off)
      shown.performClick(nil)
      #expect(isOn && !answers)
      shown.performClick(nil)
      #expect(!isOn)
    }
  }

  private static func switches(in view: NSView) -> [NSSwitch] {
    (view as? NSSwitch).map { [$0] } ?? view.subviews.flatMap(switches)
  }
}
