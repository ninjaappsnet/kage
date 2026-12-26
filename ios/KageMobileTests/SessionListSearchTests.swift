import ComposableArchitecture
import Foundation
import OSLog
import Testing
import UIKit

@testable import KageMobileKit

/// What a search on the first screen finds, and what it leaves behind.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct SessionListSearchTests {
  private static var studio: MacSnapshot {
    var snapshot = MacSnapshot.made([
      .made(
        "app",
        [
          .made("main", [.made("Fix the login", .busy), .made("zsh")], branch: "main"),
          .made("Paywall", [], branch: "feat/checkout"),
        ], in: "Work"),
      .made("Işık Résumé", [.made("trunk", [.made("Plant roses", .awaitingInput)])], in: "Home"),
    ])
    snapshot.workspaces = ["Work", "Home"].map { MacSnapshot.Workspace(id: $0, name: $0) }
    return snapshot
  }

  private static let mini = MacSnapshot.made(
    "mini", [.made("site", [.made("site", [.made("Deploy the login", .idle)])])])

  private func found(_ words: String, _ bench: SessionBench) -> [String] {
    var bench = bench
    bench.state.sessionList.search = words
    return (bench.list.found ?? []).map { hit in
      ([hit.title] + hit.places).joined(separator: " | ")
    }
  }

  @Test
  func projectsWorktreesBranchesAndTabsAreFoundEachOnceWithTheirPlace() {
    let bench = SessionBench(Self.studio, Self.mini)
    #expect(found("login", bench) == ["Fix the login | main | app | Studio", "Deploy the login | site | mini"])
    #expect(found("app", bench) == ["app | Studio"])
    #expect(found("paywall", bench) == ["Paywall | feat/checkout | app | Studio"])
    #expect(found("checkout", bench) == ["Paywall | feat/checkout | app | Studio"])
    #expect(found("zsh", bench) == ["zsh | main | app | Studio"])
    #expect(found("site", bench) == ["site | mini"], "a project and its only worktree of the same name are one")
    #expect(found("app paywall", bench) == ["Paywall | feat/checkout | app | Studio"], "several words narrow it")
  }

  @Test
  func withOneMacNoResultNamesIt() {
    #expect(found("login", SessionBench(Self.studio)) == ["Fix the login | main | app"])
  }

  @Test(arguments: ["ISIK", "ışık", "IŞIK", "isik resume", "RÉSUMÉ", "İşık", " resume  "])
  func caseAndAccentsDoNotMatter(words: String) {
    #expect(found(words, SessionBench(Self.studio)) == ["Işık Résumé"], "\(words)")
  }

  @Test
  func aFoldHidesNothingAndAnotherWorkspaceIsNamed() {
    var bench = SessionBench(Self.studio, Self.mini)
    bench.state.sessionList.folded = Set(bench.state.macs.ids)
    #expect(found("login", bench).count == 2)
    bench.state.sessionList.workspace = "Work"
    #expect(found("login", bench) == ["Fix the login | main | app | Studio", "Deploy the login | site | mini"])
    #expect(found("roses", bench) == ["Plant roses | Işık Résumé | Studio | Home"])
    #expect(found("trunk", bench) == ["trunk | Işık Résumé | Studio | Home"])
    #expect(found("app", bench) == ["app | Studio"])
  }

  @Test
  func ofAnAwayMacProjectsAndWorktreesAreFoundWithItsStatusAndNoTabs() {
    var bench = SessionBench(Self.studio, Self.mini)
    bench.state.macs[1].phase = .stopped(.notAccepted)
    #expect(found("login", bench) == ["Fix the login | main | app | Studio"])
    #expect(found("site", bench) == ["site | mini"])
    bench.state.sessionList.search = "site"
    #expect(bench.list.found?.map(\.status) == [bench.list.macs[1].status])
    #expect(bench.list.macs[1].status != nil)
  }

  @Test
  func whenNothingFitsTheListSaysSoAndWithoutWordsItStaysAsItWas() {
    var bench = SessionBench(Self.studio)
    let before = bench.list
    #expect(before.found == nil)
    bench.state.sessionList.search = ""
    #expect(bench.list.found == nil)
    bench.state.sessionList.search = "  "
    #expect(bench.list.found == nil)
    #expect(bench.list == before)
    #expect(found("nowhere", bench) == [])
  }

  @Test
  func aResultEndsTheSearchAndAProjectOpensItsPageAtTheWorktree() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: Self.studio)
    let place = ProjectPlace(mac: phone.studio.id, project: "/app")
    let tab = ProjectsFeature.OpenTab(mac: phone.studio.id, tab: "Fix the login")
    let worktree = MacWorktree(mac: phone.studio.id, worktree: "/tree/Paywall")
    await phone.search("log")
    #expect(phone.state.projects.sessionList.search == "log")
    await phone.send(.projects(.sessionList(.resultOpened(.session(tab)))))
    #expect(phone.state.projects.sessionList == SessionListState())
    await phone.search("log")
    await phone.send(.projects(.tabOpened(tab)))
    #expect(phone.state.projects.sessionList == SessionListState())

    await phone.search("pay")
    await phone.send(.projects(.sessionList(.resultOpened(.project(place, worktree)))))
    #expect(phone.state.projects.sessionList == SessionListState(pages: [.project(place)], shownWorktree: worktree))
    #expect(phone.state.projects.openTab == tab, "a project's page closed the open session")
    await phone.send(.projects(.sessionList(.pagesChanged([]))))
    #expect(phone.state.projects.sessionList == SessionListState())
  }

  @Test
  func aResultThatIsGoneOpensNothingAndIsNoLongerFound() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: Self.studio)
    let gone = ProjectPlace(mac: phone.studio.id, project: "/gone")
    await phone.search("x")
    await phone.send(.projects(.sessionList(.resultOpened(.project(gone, nil)))))
    #expect(phone.state.projects.sessionList == SessionListState())
    await phone.search("app")
    #expect(SessionListContent(phone.state.projects).found?.map(\.title) == ["app"])
    var without = Self.studio
    without.repositories.removeFirst()
    await phone.refresh(studio: without)
    #expect(SessionListContent(phone.state.projects).found == [])
  }

  @Test
  func endingTheSearchBringsTheListBackAndTheLockForgetsTheWords() async throws {
    let phone = try TypingPhone()
    await phone.arrive(studio: Self.studio)
    await phone.send(.projects(.sessionList(.foldChanged(phone.studio.id, isFolded: true))))
    await phone.send(.projects(.sessionList(.workspaceChosen("Work"))))
    let before = phone.state.projects.sessionList
    let content = SessionListContent(phone.state.projects)
    await phone.search("login")
    #expect(SessionListContent(phone.state.projects) != content)
    await phone.search(nil)
    #expect(phone.state.projects.sessionList == before)
    #expect(SessionListContent(phone.state.projects) == content)

    await phone.search("planted-words")
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.state.root == .locked)
    #expect(phone.state.projects.sessionList == before)
    #expect(!String(describing: phone.state).contains("planted-words"))
  }

  @Test(.timeLimit(.minutes(1)))
  func whatIsTypedIsLeftAsItIs() async throws {
    let app = try AppWithMac()
    try #require(await app.connects(answering: Self.studio))
    let field = try await app.searchField()
    #expect(field.autocorrectionType == .no)
    #expect(field.autocapitalizationType == .none)
    #expect(field.spellCheckingType == .no)
    #expect(field.inlinePredictionType == .no)
    #expect(field.smartDashesType == .no)
    #expect(field.smartQuotesType == .no)
    #expect(field.smartInsertDeleteType == .no)
    #expect(field.accessibilityTraits.contains(.searchField))
  }

  @Test(.timeLimit(.minutes(1)))
  func theAppShowsWhatIsFoundOrThatNothingFitsAndOpensAWorktreeInSight() async throws {
    var snapshot = Self.studio
    snapshot.repositories.append(.made("long", (1...30).map { .made("w\($0)", [.made("shell \($0)")]) }))
    let app = try AppWithMac()
    try #require(await app.connects(answering: snapshot))
    let reader = AccessibilityClient(app.window)
    try #require(await reader.finds("All Projects, 3") != nil, "\(reader.labels)")
    let field = try await app.searchField()
    try #require(field.becomeFirstResponder())
    #expect(await app.window.becomes { app.state.projects.sessionList.search == "" })
    field.insertText("nowhere")
    let nothing = "No session, project, worktree or branch fits “nowhere”."
    #expect(await reader.finds(nothing) != nil, "\(reader.labels)")
    #expect(reader.element("All Projects, 3") == nil, "\(reader.labels)")
    field.text = ""
    field.insertText("w30")
    let row = try #require(await reader.finds { $0.contains("w30") }, "\(reader.labels)")
    #expect(reader.activate(row))
    #expect(await app.window.becomes { app.state.projects.sessionList.search == nil })
    let shown = await app.window.becomes {
      reader.element("New Conversation in w30").map {
        app.window.window.bounds.contains($0.accessibilityFrame) && $0.accessibilityFrame.minY > 100
      } == true
    }
    #expect(shown, "\(reader.messages)")
    #expect(app.state.projects.sessionList.pages.count == 1)
    #expect(app.state.projects.openTab == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func whatIsFoundBeginsBelowTheFieldAlsoWhereItsFirstRowIsTallerThanTheScreen() async throws {
    var snapshot = Self.studio
    snapshot.repositories += (1...9).map { .made("p\($0)", [.made("w", [.made("a long title of tab \($0)", .idle)])]) }
    let app = try AppWithMac(size: CGSize(width: 402, height: 420))
    app.window.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    try #require(await app.connects(answering: snapshot))
    let field = try await app.searchField()
    try #require(field.becomeFirstResponder())
    let list = try #require(app.window.first(UICollectionView.self))
    for words in ["long", "nowhere", "title", ""] {
      list.setContentOffset(CGPoint(x: 0, y: 90), animated: false)
      field.text = ""
      field.insertText(words)
      let isAtTop = await app.window.becomes(within: 3) {
        app.state.projects.sessionList.search == words && abs(list.contentOffset.y + list.adjustedContentInset.top) < 2
      }
      #expect(isAtTop, "\(words) begins at \(list.contentOffset.y) of \(-list.adjustedContentInset.top)")
    }
    field.insertText("long")
    list.setContentOffset(CGPoint(x: 0, y: 300), animated: false)
    let reader = AccessibilityClient(app.window)
    #expect(reader.activate(try #require(await reader.finds("Cancel"))))
    #expect(
      await app.window.becomes(within: 3) {
        app.state.projects.sessionList.search == nil && abs(list.contentOffset.y + list.adjustedContentInset.top) < 2
      })
  }

  @Test(.timeLimit(.minutes(1)))
  func theWordsLeaveNoTrace() async throws {
    let word = "kagesearch\(UUID().uuidString.prefix(8))"
    let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
    let planted = home.appending(path: "tmp/planted-\(UUID().uuidString)")
    try Data("x \(word)planted y".utf8).write(to: planted)
    defer { try? FileManager.default.removeItem(at: planted) }
    let start = Date()
    Logger(subsystem: "net.ninjaapps.kage.tests", category: "NoTrace").notice("planted-in-the-log")
    let written = try await StandardOutput.written {
      SupaLogger("NoTrace").info("planted-in-the-output")
      let app = try AppWithMac()
      try #require(await app.connects(answering: Self.studio))
      let field = try await app.searchField()
      try #require(field.becomeFirstResponder())
      field.insertText(word)
      try #require(await app.window.becomes { app.state.projects.sessionList.search == word })
      app.enter(.background)
      #expect(await app.window.becomes { app.state.root == .locked })
      #expect(!String(describing: app.state).contains(word))
      #expect(await app.window.becomes { !field.isFirstResponder && field.text?.isEmpty != false })
    }
    #expect(NoTrace.files(below: home, holding: word + "planted") == [planted.lastPathComponent])
    try FileManager.default.removeItem(at: planted)
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let logged = try store.getEntries(at: store.position(date: start)).map(\.composedMessage)
    #expect(logged.contains { $0.contains("planted-in-the-log") })
    #expect(written.contains("planted-in-the-output"))
    #expect(NoTrace.files(below: home, holding: word).isEmpty)
    #expect(logged.allSatisfy { !$0.contains(word) })
    #expect(!written.contains(word))
  }
}

extension AppWithMac {
  fileprivate func searchField() async throws -> UISearchTextField {
    _ = await window.becomes { self.window.first(UISearchTextField.self)?.window != nil }
    return try #require(window.first(UISearchTextField.self), "there is no search")
  }
}

extension TypingPhone {
  fileprivate func search(_ words: String?) async { await send(.projects(.sessionList(.searchChanged(words)))) }
}
