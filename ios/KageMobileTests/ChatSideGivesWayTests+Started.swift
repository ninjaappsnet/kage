import Testing
import UIKit

@testable import KageMobileKit

/// What a chat that was just started says above its message box while its first message is still there.
nonisolated enum SaidOfAStart: CaseIterable {
  case unknown
  case notReady(DeviceClaudeStart.Reason)
  case readyNow
  case begunAlready

  /// A new reason doesn't compile until it has its place here.
  static let allCases: [Self] =
    [.unknown] + sequence(first: .shellBusy, next: after).map(Self.notReady)
    + [.readyNow, .begunAlready]

  private static func after(_ because: DeviceClaudeStart.Reason) -> DeviceClaudeStart.Reason? {
    switch because {
    case .shellBusy: .notRunning
    case .notRunning: .asks
    case .asks: .noStateFile
    case .noStateFile: nil
    }
  }

  var words: String {
    switch self {
    case .unknown: DeviceClaudeStart.noReason
    case .notReady(.shellBusy): "is still busy"
    case .notReady(.notRunning): "isn't running in this tab"
    case .notReady(.asks): "Claude asks something first"
    case .notReady(.noStateFile): DeviceClaudeStart.noReason
    case .readyNow: "Tap Send to send it."
    case .begunAlready: "This conversation has begun already."
    }
  }
}

@MainActor
private struct StartedChat {
  let app: AppWithMac
  let place: MacWorktree
  let tab: UUID

  /// The tab is open, Claude isn't ready, and the first message waits in the box.
  init() async throws {
    app = try AppWithMac()
    try app.window.fillsTheScreen()
    app.window.window.makeKeyAndVisible()
    try #require(await app.connects(answering: .thatStartsClaude()))
    place = MacWorktree(mac: app.paired.id, worktree: ChatStartPhone.folder)
    for action in [ChatStartAction.newTapped(place), .textChanged(place, "hello"), .sendTapped(place)] {
      app.send(.projects(.chatStart(action)))
    }
    let (app, place) = (app, place)
    try #require(await app.window.becomes { app.typing.connection?.stage == .opening })
    app.typing.accept()
    try #require(await app.window.becomes { app.typing.runsInFlight == 1 })
    app.typing.answerRun(.success(KageSSHOutput(exitStatus: 0, output: Data("{\"tab\":\"open\"}\n".utf8))))
    try #require(await app.window.becomes { !app.mac.chats.isEmpty })
    app.mac.sendChat(.starting(DeviceClaudeStart(because: .shellBusy)))
    try #require(await app.window.becomes { app.window.window.rootViewController?.presentedViewController == nil })
    tab = try #require(app.state.projects.chatStart.starts[place]?.tab)
  }

  var notice: ChatSendState.Notice? { app.state.projects.chatSend.notices.values.first }

  func says(_ said: SaidOfAStart) async throws {
    switch said {
    case .unknown: app.mac.sendChat(.starting(DeviceClaudeStart()))
    case .notReady(let because): app.mac.sendChat(.starting(DeviceClaudeStart(because: because)))
    case .readyNow: break
    case .begunAlready: app.mac.sendChat(.opened(ChatPages.talk(2).page(1...2)))
    }
    if case .begunAlready = said {
    } else {
      app.send(.projects(.chatStart(.patienceOver(place, tab: tab))))
      try #require(await app.window.becomes { notice != nil })
    }
    if case .readyNow = said { app.mac.sendChat(.opened(ChatPages.empty("new"))) }
    let isSaid = await app.window.becomes { notice?.text.contains(said.words) == true }
    try #require(isSaid, "\(said): \(notice?.text ?? "nothing")")
  }
}

/// Every reason the app can show, whatever type it is made of.
extension ChatSideGivesWayTests {
  @Test(.timeLimit(.minutes(10)), .onAPhone, arguments: Reason.sizes)
  func whatAStartedChatSaysIsInSightFromItsFirstLine(_ size: UIContentSizeCategory) async throws {
    for said in SaidOfAStart.allCases {
      let started = try await StartedChat()
      let window = started.app.window
      window.window.traitOverrides.preferredContentSizeCategory = size
      try #require(await window.becomes { window.first(ComposeTextView.self) != nil })
      let box = try #require(window.first(ComposeTextView.self))
      try await window.onItsSide {
        let written = WrittenIn(window: window, box: box, page: window.window, keyboard: try ScreenKeyboard())
        try await written.takesTheKeyboard()
        try await started.says(said)
        let notice = try #require(started.notice)
        try await written.expectsTheReason(
          notice.text, hasTerminal: notice.offersTerminal, size, "\(said), \(size.rawValue)")
        #expect(written.box.text == "hello", "\(said)")
      }
    }
  }

  /// What speaks against a file's conversation is said right before a message goes, so ``MacAnswer`` has its sentences:
  /// a tap can't bring them, because Send is off by then.
  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func overAFileWhoseConversationChangedSendTakesNoTap() async throws {
    try await ShownCard.overAFile { card, written in
      await written.write("Shorter, please")
      try #require(await written.window.becomes { !written.isOff("Send") })
      card.app.mac.sendChat(.opened(ChatPages(conversation: "another", rows: ChatPages.talk(2).rows).page(1...2)))
      #expect(await written.window.becomes { written.isOff("Send") })
      #expect(card.app.state.projects.chatSend.notices.isEmpty)
      #expect(written.box.text == "Shorter, please" && card.app.typing.said.isEmpty)
    }
  }

  /// A new place needs a row above, or its reasons in ``MacAnswer``.
  @Test
  func everyPlaceThatWritesAReasonIsCounted() throws {
    let written = try AppSources.all().mapValues { source in
      source.split(separator: "\n").filter { $0.contains(/notices\[[^\]]*\(?[^\]]*\)?\] = (?!nil)/) }.count
    }
    #expect(written.filter { $0.value > 0 } == ["ChatSendPresenter.swift": 3, "ChatStartWatch.swift": 3])
  }
}
