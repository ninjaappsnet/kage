import AVKit
import ComposableArchitecture
import Foundation
import Testing
import UIKit

@testable import KageMobileKit

/// Once the lock is closed nothing the app showed can be read, not even below its cover, and what a person had written
/// is there again after Face ID.
@MainActor
@Suite(.serialized)
struct LeavingAppTests {
  enum Shown: CaseIterable {
    case sessions
    case pairingCode
    case pairingCodeInItsSheet
    case notificationSettings
    case files
    case namedFile
    case fullScreenVideo
    case unread
    case pullRequest
    case newConversation
    case alert
    case alertOverASheet
    case menu

    /// iOS closes a menu for good.
    var comesBack: Bool { self != .menu && self != .fullScreenVideo }

    /// The system's player goes a few frames after its video, with empty controls.
    var emptyControls: Set<String> {
      self == .fullScreenVideo ? ["Media", "Volume", "Current position", "(null) remaining", "(null) elapsed"] : []
    }
  }

  /// What the app presents over its content, by file and kind, and the row above that shows it.
  private static let presentations: [String: [Shown]] = [
    "AppView.swift: sheet": [.pairingCodeInItsSheet],
    "ChatView.swift: sheet": [.namedFile],
    "PushSettingsView.swift: sheet": [.notificationSettings],
    "SessionListView.swift: sheet": [.files],
    "WorktreeNews.swift: sheet": [.unread, .pullRequest, .newConversation],
  ]

  private static let advice = """
    What is presented stays in the tree while it goes away with an animation. Add a row to Shown that opens the new \
    one, so that this suite sees that nothing of it can be read once the lock is closed.
    """

  @Test
  func everySheetHasARow() throws {
    let found = Self.presentations(in: try AppSources.all())
    #expect(found == Self.presentations.mapValues(\.count), "\(Self.advice)")
  }

  @Test
  func aNewSheetIsNoticed() throws {
    let kinds = ["sheet", "popover", "fullScreenCover", "confirmationDialog", "inspector"]
    let source = kinds.map { "content.\($0)(isPresented: $isShown) { Text(name) }" }.joined(separator: "\n")
    let found = Self.presentations(in: ["New.swift": source + "\n  sheet(\n"])
    #expect(found == Dictionary(uniqueKeysWithValues: kinds.map { ("New.swift: \($0)", $0 == "sheet" ? 2 : 1) }))
  }

  private static func presentations(in sources: [String: String]) -> [String: Int] {
    let presentation = /\b(sheet|popover|fullScreenCover|confirmationDialog|inspector)\(/.wordBoundaryKind(.simple)
    return sources.reduce(into: [:]) { found, source in
      for match in source.value.matches(of: presentation) { found["\(source.key): \(match.1)", default: 0] += 1 }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: Shown.allCases)
  func nothingIsReadOnceTheLockIsClosed(_ shown: Shown) async throws {
    let phone = try await shown.open()
    let frames = await phone.leaves()
    let read = frames.filter { $0.isLocked && !shown.emptyControls.isSuperset(of: $0.labels) }
    #expect(read.isEmpty, "\(shown): \(read.count) of \(frames.count) frames, the first: \(read.first?.labels ?? [])")
    #expect(frames.last?.isLocked == true)
    #expect(frames.last?.isPresenting == false, "\(shown) is still presented")
    guard shown.comesBack else { return }
    let back = await phone.comesBack()
    #expect(phone.showsSign, "\(shown) isn't there any more: \(phone.reader.labels)")
    let empty = back.filter { $0.isPresenting && $0.labels.isEmpty }
    #expect(empty.isEmpty, "\(shown) came back empty in \(empty.count) of \(back.count) frames")
  }

  @Test(.timeLimit(.minutes(2)), arguments: Shown.allCases.filter(\.comesBack))
  func whatWasShownIsThereAgainForSomebodyWhoIsBackAtOnce(_ shown: Shown) async throws {
    let phone = try await shown.open()
    let frames = await phone.leaves(watching: 0)
    try #require(frames.last?.isLocked == true)
    _ = await phone.comesBack()
    #expect(phone.showsSign, "\(shown) isn't there any more: \(phone.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func theFirstMessageOfANewConversationIsKept() async throws {
    let phone = try await Shown.newConversation.open()
    let box = { phone.window.window.rootViewController?.presentedViewController?.view.first(ComposeTextView.self) }
    try #require(await phone.window.becomes { box() != nil })
    box()?.insertText("Look at the menu")
    try #require(await phone.window.becomes { phone.store.withState { $0.projects.chatStart.starts.count == 1 } })
    _ = await phone.leaves()
    try #require(box() == nil)
    _ = await phone.comesBack()
    #expect(await phone.window.becomes { box()?.text == "Look at the menu" }, "\(box()?.text ?? "no box")")
  }

  @Test(.timeLimit(.minutes(1)))
  func theDraftOfAChatIsKeptAlsoOverAFile() async throws {
    let chat = try await ShownChat()
    try await chat.write("Not sent yet")
    let phone = try await Shown.opensAFile(in: chat)
    let boxes = { phone.window.window.all(ComposeTextView.self).map(\.text) }
    try #require(await phone.window.becomes { boxes().contains("Not sent yet") })
    _ = await phone.leaves()
    try #require(boxes().isEmpty)
    _ = await phone.comesBack()
    #expect(phone.store.withState { Array($0.projects.drafts.values) } == ["Not sent yet"])
    #expect(await phone.window.becomes { boxes().contains("Not sent yet") }, "\(boxes())")
  }

  @Test(.timeLimit(.minutes(1)), arguments: [Shown.pairingCode, .pairingCodeInItsSheet])
  func thePairingUnderWayIsKept(_ shown: Shown) async throws {
    let phone = try await shown.open()
    let before = phone.store.withState { ($0.pairing?.invite, $0.pairing?.step) }
    _ = await phone.leaves()
    _ = await phone.comesBack()
    let after = phone.store.withState { ($0.pairing?.invite, $0.pairing?.step) }
    #expect(before.0 != nil && after.0 == before.0 && after.1 == before.1)
    #expect(phone.showsSign, "\(phone.reader.labels)")
  }
}

extension LeavingAppTests.Shown {
  @MainActor
  func open() async throws -> LeavingPhone {
    switch self {
    case .sessions: return try await Self.app().showing("All Projects")
    case .pairingCode: return try await Self.pairs(hasMac: false)
    case .pairingCodeInItsSheet: return try await Self.pairs(hasMac: true)
    case .notificationSettings:
      let app = try await Self.app()
      app.store.send(.projects(.push(.settingsShown(Self.mac(of: app)))))
      return try await app.showing("Notifications")
    case .files:
      let app = try AppWithMac()
      try #require(await app.connects())
      app.browseFiles()
      try #require(await app.window.becomes { app.mac.files.asks.count == 1 })
      app.mac.files.list(0, "plans.txt")
      return try await LeavingPhone(app).showing("plans.txt")
    case .namedFile: return try await Self.opensAFile(in: ShownChat())
    case .fullScreenVideo: return try await Self.playsAVideo(in: ShownChat())
    case .unread:
      let app = try await Self.app(.unread([MacNews.notification(UUID(), body: "Finished the greeting")]))
      app.store.send(.projects(.unread(.shownChanged(true))))
      return try await app.showing("Finished the greeting")
    case .pullRequest:
      let app = try await Self.app(.pullRequest())
      app.store.send(.projects(.pullRequests(.shownChanged(Self.worktree(of: app)))))
      return try await app.showing("Greet people by name")
    case .newConversation: return try await Self.startsAConversation()
    case .alert:
      let app = try await Self.app()
      app.store.send(.projects(.forgetTapped(Self.mac(of: app))))
      return try await app.showing("Forget Studio?")
    case .alertOverASheet: return try await Self.asksOverASheet()
    case .menu:
      let app = try AppWithMac()
      app.window.window.makeKeyAndVisible()
      try #require(await app.connects(answering: .thatStartsClaude()))
      try await app.openPage()
      let phone = LeavingPhone(app)
      try #require(await phone.reader.finds { $0.hasPrefix("New Tab in ") }?.accessibilityActivate() == true)
      return try await phone.showing("Claude as Personal")
    }
  }

  @MainActor
  static func opensAFile(in chat: ShownChat) async throws -> LeavingPhone {
    chat.app.send(.projects(.namedFileTapped(.scripted(NamedPage.text.path, on: chat.app.paired.id))))
    try await NamedPage.text.comes(from: chat.app, to: chat.reader)
    return try await LeavingPhone(chat.app, chat.reader).showing("notes.txt")
  }

  @MainActor
  private static func playsAVideo(in chat: ShownChat) async throws -> LeavingPhone {
    chat.app.send(.projects(.namedFileTapped(.scripted(NamedPage.video.path, on: chat.app.paired.id))))
    try await NamedPage.video.comes(from: chat.app, to: chat.reader)
    let phone = LeavingPhone(chat.app, chat.reader)
    let sheet = try #require(chat.window.window.rootViewController?.presentedViewController)
    let player = try #require(sheet.descendants.compactMap { $0 as? AVPlayerViewController }.first)
    let enter = Selector(("enterFullScreenAnimated:completionHandler:"))
    try #require(player.responds(to: enter))
    player.perform(enter, with: nil, with: nil)
    try #require(
      await phone.window.becomes { player.presentedViewController != nil || sheet.presentedViewController != nil })
    return try await phone.showing("Video", inMotion: true)
  }

  @MainActor
  private static func startsAConversation() async throws -> LeavingPhone {
    let app = try AppWithMac()
    app.window.window.makeKeyAndVisible()
    try #require(await app.connects(answering: .thatStartsClaude()))
    let folder = MacWorktree(mac: app.paired.id, worktree: ChatStartPhone.folder)
    app.send(.projects(.chatStart(.newTapped(folder))))
    return try await LeavingPhone(app).showing("Claude starts here on Studio")
  }

  @MainActor
  private static func asksOverASheet() async throws -> LeavingPhone {
    let phone = try await startsAConversation()
    phone.store.send(.projects(.forgetTapped(mac(of: phone))))
    let app = try #require(phone.bench as? AppWithMac)
    await app.clock.advance(by: AlertQueue.screenGap)
    return try await phone.showing("Forget Studio?")
  }

  @MainActor
  private static func pairs(hasMac: Bool) async throws -> LeavingPhone {
    let phone = try CutOffPhone(hasMac: hasMac, unlocking: ScriptedBiometrics(isGranting: true))
    let invite = phone.mac.opensAWindow(until: CutOffPhone.windowEnds)
    let shown = try LeavingPhone(phone)
    try #require(await shown.window.becomes { phone.state.lock.isOpen })
    if hasMac { phone.sendNow(.projects(.addMacTapped)) }
    phone.sendNow(.pairing(.inviteScanned(invite.text)))
    try #require(await shown.window.becomes { phone.digits != nil })
    return try await shown.showing(try #require(phone.digits).map(String.init).joined(separator: " "))
  }

  @MainActor
  private static func app(_ news: MacNews = .nothing) async throws -> LeavingPhone {
    let app = try AppWithMac()
    try #require(await app.window.becomes { app.mac.stage == .opening })
    app.mac.accept()
    try #require(await app.window.becomes { app.mac.asksInFlight > 0 })
    app.mac.answer(.success(MacSnapshot.studio().answer([NewsPhone.place: news])))
    try #require(await app.window.becomes { app.connection?.snapshot != nil })
    return LeavingPhone(app)
  }

  @MainActor
  private static func mac(of phone: LeavingPhone) -> PairedMac.ID {
    phone.store.withState { $0.projects.macs[0].id }
  }

  @MainActor
  private static func worktree(of phone: LeavingPhone) -> MacWorktree {
    MacWorktree(mac: mac(of: phone), worktree: NewsPhone.place)
  }
}

extension UIViewController {
  fileprivate var descendants: [UIViewController] { children + children.flatMap(\.descendants) }
}
