import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct PushEventTests {
  let phone = PushPhone()
  let surface = UUID()
  let tab = TabID()
  let bench: PushBench
  let host: WorktreeContentHost

  init() throws {
    bench = try PushBench(phone)
    let paneID = PaneID()
    let layout = PaneLayout(
      tree: SplitTree(view: paneID),
      panes: [Pane(id: paneID, tabs: [Self.item(tab, surface)], selectedTabID: tab)], focusedPaneID: paneID)
    host = WorktreeContentHost(
      worktree: Worktree(
        id: WorktreeID("/tmp/colours/wt"), name: "paint", detail: "",
        workingDirectory: URL(filePath: "/tmp/colours/wt"), repositoryRootURL: URL(filePath: "/tmp/colours")),
      runtime: ContentRuntime(), clock: bench.clock, runSetupScript: false)
    host.layout = { layout }
    host.isSelected = { true }
    host.registerSurfaceState(for: surface)
  }

  static func item(_ tab: TabID, _ surface: UUID) -> TabItem {
    TabItem(
      id: tab, title: "Tab",
      content: ContentSnapshot(
        id: ContentID(rawValue: surface), state: .terminal(TerminalContentState(workingDirectory: nil))))
  }

  func say(_ reports: ProgramStatusReport...) async {
    for report in reports {
      bench.dependencies { host.handleProgramStatus(surfaceID: surface, report: report) }
      await bench.settle()
    }
  }

  func said() throws -> [DevicePushMessage] { try bench.messages(phone) }

  func look(_ isLooking: Bool) {
    bench.screen.setValue(
      isLooking
        ? MacScreen(isKageInFront: true, isWindowUncovered: true, isDisplayAwake: true, isUnlocked: true)
        : MacScreen())
  }

  func message(_ kind: DevicePushKind, _ text: String) -> DevicePushMessage {
    DevicePushMessage(kind: kind, tab: tab.rawValue, title: "colours · paint", text: text)
  }

  // MARK: - The four events.

  @Test(.dependencies) func aQuestionComesWithItsText() async throws {
    await say(.claude(.working), .question)
    #expect(try said() == [message(.question, "Which colour? (Red · Green)")])
  }

  @Test(.dependencies) func aPermissionNamesTheToolAndWhatItWants() async throws {
    await say(.claude(.working), .permission)
    #expect(try said() == [message(.permission, "Bash: touch /tmp/made-up")])
  }

  @Test(.dependencies) func anErrorComesWithItsText() async throws {
    await say(.claude(.working), .claude(.error, nil, "API Error: Connection refused"))
    #expect(try said() == [message(.failed, "API Error: Connection refused")])
  }

  @Test(.dependencies) func aFinishedTurnBringsTheBeginningOfTheAnswer() async throws {
    let asked = bench.answer
    let surface = surface
    asked.setValue { $0 == surface ? "Both walls are green now." : nil }
    await say(.claude(.working), .claude(.done))
    #expect(try said() == [message(.finished, "Both walls are green now.")])
  }

  @Test(.dependencies) func afterTwoSecondsItIsFinishedWithoutTheAnswer() async throws {
    let clock = bench.clock
    bench.answer.setValue { _ in
      try? await clock.sleep(for: .seconds(60))
      return "too late"
    }
    await say(.claude(.working), .claude(.done))
    await bench.pass(1.9)
    #expect(try said() == [])
    await bench.pass(0.2)
    #expect(try said() == [message(.finished, "Finished")])
    await bench.pass(120)
    #expect(try said().count == 1)
  }

  @Test(.dependencies) func wordsThatAreMissingAreReplacedByTheKind() async throws {
    await say(.claude(.blocked, .question), .claude(.blocked, .permission), .claude(.error))
    #expect(try said().map(\.text) == ["Has a question", "Needs your permission", "Stopped with an error"])
  }

  @Test(.dependencies) func aSleepingTabReportsLikeALiveOne() async throws {
    let body = "state=blocked:kind=question:app=claude-code:msg=" + Data("answer: Now?".utf8).base64EncodedString()
    bench.dependencies {
      host.handleDormantOSCSequence(
        surfaceID: surface, sequence: ZmxOSCSequence(code: 7501, payload: Array(body.utf8)))
    }
    await bench.settle()
    #expect(try said() == [message(.question, "Now?")])
  }

  // MARK: - Claude's answer in its conversation file.

  @Test func theAnswerIsWhatClaudeSaidLast() {
    let earlier = ClaudeRow.user("Paint it") + ClaudeRow.says("I'll look first.") + ClaudeRow.uses("1", "Bash", [:])
    let used = earlier + ClaudeRow.returns("1", "ok")
    #expect(ClaudeAnswer.beginning(in: ClaudeRow.user("Hi") + ClaudeRow.says("Hello.")) == "Hello.")
    #expect(ClaudeAnswer.beginning(in: used + ClaudeRow.says("Painted.")) == "Painted.")
    #expect(ClaudeAnswer.beginning(in: used + ClaudeRow.says("Painted.") + ClaudeRow.bookkeeping) == "Painted.")
    #expect(ClaudeAnswer.beginning(in: used + ClaudeRow.says("First.") + ClaudeRow.says("Second.")) == "First.")
    let aside = ClaudeRow.assistant([["type": "text", "text": "A helper's words"]], ["isSidechain": true])
    #expect(ClaudeAnswer.beginning(in: used + ClaudeRow.says("Painted.") + aside) == "Painted.")
  }

  @Test func wordsOfAnEarlierTurnAreNeverTheAnswer() {
    let before = ClaudeRow.user("Paint it") + ClaudeRow.says("Painted.")
    #expect(ClaudeAnswer.beginning(in: before + ClaudeRow.user("And the door?")) == nil)
    #expect(ClaudeAnswer.beginning(in: before + ClaudeRow.queued("And the door?", origin: nil)) == nil)
    #expect(ClaudeAnswer.beginning(in: before + ClaudeRow.uses("1", "Bash", [:])) == nil)
    #expect(ClaudeAnswer.beginning(in: before + ClaudeRow.returns("1", "ok")) == nil)
    #expect(ClaudeAnswer.beginning(in: before + Data("{\"type\":".utf8)) == nil)
    #expect(ClaudeAnswer.beginning(in: Data()) == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func theAnswerComesFromTheFileOfTheTabsOwnClaude() async throws {
    let gate = try DeviceGateHost()
    defer { gate.shutdown() }
    let claude = try await FakeClaude.start(in: gate)
    try claude.isIn(FakeClaude.first)
    try claude.write(Data(), to: FakeClaude.first)
    let process = try #require(claude.found(home: gate.paths.home))
    #expect(ClaudeAnswer.beginning(of: process) == nil)
    try claude.write(ClaudeRow.user("Paint it"), to: FakeClaude.first)
    #expect(ClaudeAnswer.beginning(of: process) == nil)
    let text = await ClaudeAnswer.wait(
      for: { process },
      pause: {
        try await claude.write(ClaudeRow.says("Painted."), to: FakeClaude.first)
      })
    #expect(text == "Painted.")
    let filler = ClaudeRow.user(String(repeating: "x", count: Int(ClaudeAnswer.farthest) + 10))
    try claude.write(filler, ClaudeRow.says("Painted again."), to: FakeClaude.first)
    #expect(ClaudeAnswer.beginning(of: process) == "Painted again.")
    try claude.write(Data("{\"type\":\"assis".utf8), to: FakeClaude.first)
    #expect(ClaudeAnswer.beginning(of: process) == "Painted again.")
  }

  @Test func theSearchForClaudeStaysOffTheMainThread() async {
    let wasOnMain = LockIsolated<Bool?>(nil)
    // A TestStore of another suite sends everything to the main thread while it lives.
    let isRedirected = uncheckedUseMainSerialExecutor
    uncheckedUseMainSerialExecutor = false
    let search = Task.immediate {
      await ClaudeAnswer.wait(
        for: {
          wasOnMain.setValue(Thread.isMainThread)
          return nil
        }, pause: { throw CancellationError() })
    }
    uncheckedUseMainSerialExecutor = isRedirected
    _ = await search.value
    #expect(wasOnMain.value == false)
  }

  // MARK: - Through the app's own wiring.

  @Test(.dependencies, .timeLimit(.minutes(2)))
  func aReportReachesAppleAndAWaitingEventOutlivesAQuit() async throws {
    let gate = try DeviceGateHost()
    defer { gate.shutdown() }
    let apple = try await AppleStandIn.start()
    defer { apple.stop() }
    let device = try gate.addDevice()
    try DeviceRegistry(paths: gate.paths).changePush(.register(phone.address()), of: device.id)
    let keychain = MadeUpKeychain()
    let keys = PushKeychain(service: "made-up", items: keychain.items).client
    try await keys.save(MadeUpAppleKey.make())
    func live<Value>(_ body: () throws -> Value) rethrows -> Value {
      try withDependencies {
        $0.date = DateGenerator { Date() }
        $0.uuid = UUIDGenerator { UUID() }
        $0.continuousClock = ContinuousClock()
        $0.applePushClient = .live { _ in apple.url }
        $0.pushKeyClient = keys
        $0.claudeAnswerClient = .live(home: gate.paths.home, sessions: gate.paths.home.path(percentEncoded: false))
        $0.macScreenClient = .liveValue
        $0.claudeNewsClient = .liveValue
      } operation: {
        try body()
      }
    }
    apple.answers(503)
    var center = live {
      let center = PushLaunch.start(home: gate.paths.home)
      host.handleProgramStatus(surfaceID: surface, report: .question)
      return center
    }
    defer { center.stop() }
    #expect(try await gate.eventually { apple.calls.count == 1 })
    let file = DevicePushOutboxFile(paths: gate.paths)
    let waiting: PushOutboxContents? = try file.load()
    #expect(waiting?.entries.count == 1)
    apple.answers(200)
    center = live { PushLaunch.start(home: gate.paths.home) }
    #expect(try await gate.eventually { apple.calls.count == 2 })
    #expect(try await gate.eventually { try (file.load() as PushOutboxContents?)?.isEmpty == true })
    let texts = try apple.calls.map { try phone.open($0.body).text }
    #expect(texts == Array(repeating: "Which colour? (Red · Green)", count: 2))
    #expect(Set(apple.calls.map { $0.headers["apns-collapse-id"] }).count == 1)
  }

  // MARK: - What is no news.

  @Test(
    .dependencies,
    arguments: [
      .claude(.idle), .claude(.working), .claude(.clear), .claude(.done, id: "helper"),
      .claude(.error, nil, "x", id: "helper"), .claude(.blocked, .permission, "x", id: "helper"),
      .claude(.clear, id: "helper"), .claude(.blocked, .auth, "sign in"), .claude(.blocked),
      ProgramStatusReport(state: .done, app: "codex"), ProgramStatusReport(state: .done),
    ] as [ProgramStatusReport])
  func nothingElseIsNews(_ report: ProgramStatusReport) async throws {
    await say(.claude(.working), report)
    await bench.pass(3)
    #expect(bench.sent.value.isEmpty)
    await say(.question)
    #expect(try said().map(\.kind) == [.question])
  }

  @Test(.dependencies) func aHelpersReportLeavesTheTabsQuestionStanding() async throws {
    await say(.question, .claude(.done, id: "helper"), .claude(.clear, id: "helper"), .question)
    #expect(try said().count == 1)
  }

  @Test(.dependencies) func whatKagesHooksAndLaterRemindersSayIsNoNews() async throws {
    await say(.question)
    bench.dependencies {
      host.appendHookNotification(title: "Claude", body: "Which colour?", surfaceID: surface)
      host.handleAgentOSCNotification(title: "Claude Code", body: "Which colour?", surfaceID: surface)
      host.handleContextSignal(surfaceID: surface, id: "claude", metadata: "event=notify")
    }
    await bench.pass(60)
    #expect(try said().count == 1)
  }

  @Test(.dependencies) func aTurnEndedWithEscIsNoNews() async throws {
    await say(.claude(.working), .claude(.idle), .claude(.working), .claude(.idle))
    #expect(bench.sent.value.isEmpty)
  }

  // MARK: - The guards of the model that sit in front of the outbox.

  @Test(.dependencies) func wholeReport() async throws {
    let second = ProgramStatusReport.claude(.blocked, .permission, "approve Bash: touch /tmp/other")
    await say(.permission, second, second, .question, .permission)
    #expect(
      try said().map(\.text) == [
        "Bash: touch /tmp/made-up", "Bash: touch /tmp/other", "Which colour? (Red · Green)",
        "Bash: touch /tmp/made-up",
      ])
  }

  @Test(.dependencies) func noInterval() async throws {
    await say(.claude(.done), .question, .claude(.working), .question)
    #expect(try said().map(\.kind) == [.finished, .question, .question])
    #expect(host.notifications.count == 1)
  }

  @Test(.dependencies) func judgedWhenShown() async throws {
    look(true)
    await say(.question)
    look(false)
    await say(.question)
    await bench.pass(30)
    #expect(bench.sent.value.isEmpty)
    await say(.claude(.working), .question)
    #expect(try said().count == 1)
  }

  @Test(.dependencies) func phoneDecides() async throws {
    let gate = try DeviceGateHost()
    defer { gate.shutdown() }
    let device = try gate.addDevice()
    let registry = DeviceRegistry(paths: gate.paths)
    try registry.changePush(.register(phone.address()), of: device.id)
    _ = try registry.connect(device.id)
    bench.launch(storage: .live(home: gate.paths.home))
    await say(.question)
    #expect(bench.sent.value.map(\.delivery.device) == [device.id])
  }

  @Test(.dependencies) func seenForgotten() async throws {
    await say(.question)
    bench.launch()
    await say(.question)
    #expect(try said().count == 2)
  }

  @Test(.dependencies) func theSameQuestionAfterAReturnedPromptIsNews() async throws {
    await say(.question)
    bench.dependencies { host.handleProgramStatusPromptReturned(surfaceID: surface) }
    await say(.question)
    #expect(try said().count == 2)
  }

  // MARK: - What Kage shows on the Mac.

  @Test(.dependencies) func thePhoneHearsItAlsoWhenTheMacShowsNothing() async throws {
    @Shared(.settingsFile) var settings
    $settings.withLock { $0.global.richAgentNotificationsEnabled = false }
    await say(.question)
    #expect(host.notifications.isEmpty)
    #expect(try said().count == 1)
  }

  @Test(.dependencies) func theMacShowsWhatItShowedBefore() async throws {
    await say(.question)
    #expect(host.notifications.map(\.body) == ["answer: Which colour? (Red · Green)"])
  }

  // MARK: - Is somebody looking?

  @Test func everyFactMustHoldForSomebodyToLook() {
    for bits in 0..<16 {
      let screen = MacScreen(
        isKageInFront: bits & 1 != 0, isWindowUncovered: bits & 2 != 0, isDisplayAwake: bits & 4 != 0,
        isUnlocked: bits & 8 != 0)
      #expect(screen.isSeen == (bits == 15), "\(screen)")
    }
  }

  @Test func aSessionMacOSSaysNothingAboutCountsAsLocked() {
    let here = "kCGSSessionOnConsoleKey"
    #expect(MacScreen.isUnlocked([here: true]))
    #expect(MacScreen.isUnlocked([here: true, "CGSSessionScreenIsLocked": false]))
    #expect(!MacScreen.isUnlocked([here: true, "CGSSessionScreenIsLocked": true]))
    #expect(!MacScreen.isUnlocked([here: false]))
    #expect(!MacScreen.isUnlocked([:]))
    #expect(!MacScreen.isUnlocked(nil))
  }

  @Test func withoutAWindowNobodyLooks() {
    #expect(!MacScreen.look(at: nil).isWindowUncovered)
    #expect(!MacScreen.look(at: nil).isDisplayAwake)
  }

  @Test func onlyTheShownTabOfAVisiblePaneIsOnTheScreen() throws {
    look(true)
    let (left, right) = (PaneID(), PaneID())
    let hidden = (tab: TabID(), surface: UUID())
    let beside = (tab: TabID(), surface: UUID())
    var layout = PaneLayout(
      tree: try SplitTree(view: left).inserting(view: right, at: left, direction: .right),
      panes: [
        Pane(id: left, tabs: [Self.item(tab, surface), Self.item(hidden.tab, hidden.surface)], selectedTabID: tab),
        Pane(id: right, tabs: [Self.item(beside.tab, beside.surface)], selectedTabID: beside.tab),
      ], focusedPaneID: left)
    var isSelected = true
    var windowed: Set<PaneID> = []
    host.layout = { layout }
    host.isSelected = { isSelected }
    host.windowedPaneIDs = { windowed }
    func shown() -> [Bool] {
      bench.dependencies { [surface, hidden.surface, beside.surface, UUID()].map(host.isOnTheMacsScreen) }
    }
    #expect(shown() == [true, false, true, false])
    layout.tree = layout.tree.settingZoomed(.leaf(view: left))
    #expect(shown() == [true, false, false, false])
    windowed = [right]
    #expect(shown() == [true, false, true, false])
    isSelected = false
    #expect(shown() == [false, false, true, false])
    look(false)
    #expect(shown() == [false, false, false, false])
  }
}
