import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// "+" on the first screen: a project is chosen, and Claude starts there.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct SessionListNewConversationTests {
  private static func studio(tabs: Int = 1) -> MacSnapshot {
    var snapshot = MacSnapshot.made([
      .made("app", [.made("main", [.made("ask", .awaitingInput), .made("build", .busy)])], in: "Work"),
      .made("quiet", [.made("trunk", (1...tabs).map { .made("zsh \($0)") }), .made("side", [])], in: "Home"),
      .made("bare", []),
    ])
    snapshot.workspaces = ["Work", "Home"].map { MacSnapshot.Workspace(id: $0, name: $0) }
    return snapshot
  }

  private static let mini = MacSnapshot.made("mini", [.made("site", [.made("site", [.made("done", .idle)])])])

  private static var old: MacSnapshot {
    var snapshot = MacSnapshot.made("Old", [.made("attic", [.made("attic", [])])])
    snapshot.repositories[0].worktrees[0].newTabClaudeAccountID = nil
    return snapshot
  }

  private static let idle = MacSnapshot.made([.made("app", [.made("main", [.made("zsh")])])])

  @Test
  func theProjectsStandInTheOrderOfAllProjectsAndUnderTheChosenWorkspace() {
    var bench = SessionBench(Self.studio(), Self.mini)
    #expect(bench.list.offersNewConversation)
    #expect(bench.list.choices == ["Studio: app, quiet", "mini: site"])
    bench.state.sessionList.workspace = "Home"
    #expect(bench.list.choices == ["Studio: quiet"])
    bench.state.sessionList.folded = Set(bench.state.macs.ids)
    #expect(bench.list.choices == ["Studio: quiet"], "a fold hid a project")
  }

  @Test
  func aMacWhereNoneCanStartNowIsNamedWithTheReasonInPlaceOfItsProjects() {
    var bench = SessionBench(Self.studio(), Self.mini, Self.old)
    let tooOld = "Old: Update Kage on Old to start a conversation from this device."
    #expect(bench.list.choices == ["Studio: app, quiet", "mini: site", tooOld])
    bench.state.macs[1].phase = .stopped(.notAccepted)
    let away = MacConnectionFeature.StopReason.notAccepted.message
    #expect(bench.list.choices == ["Studio: app, quiet", "mini: \(away)", tooOld])
    bench.state.push.forgetting = [bench.mac("Studio")]
    #expect(bench.list.choices == ["Studio: Forgetting Studio…", "mini: \(away)", tooOld])
    #expect(bench.list.offersNewConversation, "the reasons are no longer reached")
  }

  @Test
  func aMacThatReconnectsForTheFirstTimeKeepsItsProjects() {
    var bench = SessionBench(Self.mini)
    bench.state.macs[0].phase = .connecting
    #expect(bench.list.macs[0].showsSessions)
    #expect(bench.list.choices == ["mini: site"])
  }

  @Test
  func withoutAnyProjectToStartInNothingIsOffered() {
    #expect(!SessionBench(.made([])).list.offersNewConversation)
    #expect(!SessionBench(.made([.made("bare", [])])).list.offersNewConversation)
    #expect(SessionBench(.made([]), Self.mini).list.offersNewConversation)
    #expect(SessionBench(.made([]), Self.mini).list.choices == ["Studio: No projects on this Mac yet.", "mini: site"])
  }

  @Test(.timeLimit(.minutes(1)))
  func aNewConversationInAQuietProjectTakesThreeTaps() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio()))
    try await app.tapPlus()
    #expect(await app.window.becomes { app.state.projects.sessionList.pages == [.chooseProject] })
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds("Choose a project") != nil, "\(reader.labels)")
    try await app.tap { $0.hasPrefix("quiet") }
    try await app.tap("New Conversation in trunk")
    let place = MacWorktree(mac: app.paired.id, worktree: "/tree/trunk")
    #expect(await app.window.becomes { app.state.projects.chatStart.shown == place })
  }

  @Test(.timeLimit(.minutes(1)), arguments: [false, true])
  func aProjectWithManyTabsOpensWithNewConversationInSightOnlyAfterPlus(isChosen: Bool) async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.studio(tabs: 40)))
    if isChosen { try await app.tapPlus() } else { try await app.tap { $0.hasPrefix("All Projects") } }
    try await app.tap { $0.hasPrefix("quiet") }
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds(where: { $0.hasPrefix("zsh") }) != nil, "\(reader.labels)")
    let isInSight = await app.window.becomes(within: 5) {
      reader.element("New Conversation in trunk").map { app.window.window.bounds.contains($0.accessibilityFrame) }
        ?? false
    }
    #expect(isInSight == isChosen, "\(reader.labels)")
  }

  @Test(
    .timeLimit(.minutes(3)), arguments: [402.0, 834, 1210],
    [UIContentSizeCategory.large, .extraExtraExtraLarge, .accessibilityMedium, .accessibilityExtraExtraExtraLarge])
  func theTitleStandsOnceAndWholeBesideThreeButtons(width: Double, category: UIContentSizeCategory) async throws {
    let app = try AppWithMac(size: CGSize(width: width, height: 834))
    app.window.window.traitOverrides.horizontalSizeClass = width < 600 ? .compact : .regular
    app.window.window.traitOverrides.preferredContentSizeCategory = category
    #expect(await app.connects(answering: Self.studio()))
    await app.clock.advance(by: .seconds(10))
    #expect(await app.window.becomes { app.mac.asksInFlight > 0 })
    let news = ["/tree/main": MacNews.unread([MacNews.notification(UUID(), tab: nil)])]
    app.mac.answer(.success(Self.studio().answer(news)))
    let reader = AccessibilityClient(app.window)
    for button in ["Workspace", "1 unread notification", "New Conversation"] {
      try #require(await reader.finds(button) != nil, "no \(button) in \(reader.labels)")
    }
    let isCut = await app.window.becomes(within: 1) {
      app.titles.contains { $0.bounds.width + 0.5 < $0.intrinsicContentSize.width }
    }
    #expect(!isCut, "\(app.titles.map { "\($0.frameInWindow) of \($0.intrinsicContentSize)" })")
    let size = min(category, .extraExtraExtraLarge)
    let font = UIFont.preferredFont(
      forTextStyle: .headline, compatibleWith: UITraitCollection(preferredContentSizeCategory: size))
    let whole = ("Sessions" as NSString).size(withAttributes: [.font: font]).width
    var titles: [CGRect] = []
    let standsOnce = await app.window.becomes {
      titles = Array(Set(reader.all("Sessions").map(\.accessibilityFrame)))
      return titles.count == 1 && titles[0].width >= whole * 0.8
    }
    #expect(standsOnce, "\(titles) of \(whole)")
  }

  @Test(.timeLimit(.minutes(1)))
  func theScreenWithNoSessionOffersItAsAButton() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.idle))
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds("No agent is running on this Mac.") != nil, "\(reader.labels)")
    let isOffered = await app.window.becomes { reader.all("New Conversation").count == 2 }
    #expect(isOffered, "\(reader.labels)")
    let button = try #require(reader.all("New Conversation").first { $0.accessibilityFrame.minY > 200 })
    #expect(reader.activate(button))
    #expect(await app.window.becomes { app.state.projects.sessionList.pages == [.chooseProject] })
  }

  @Test(.timeLimit(.minutes(1)))
  func withoutAnyProjectPlusIsNotThere() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: .made([])))
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds("No projects on this Mac yet.") != nil, "\(reader.labels)")
    #expect(reader.element("New Conversation") == nil)
    await app.clock.advance(by: .seconds(10))
    #expect(await app.window.becomes { app.mac.asksInFlight > 0 })
    app.mac.answer(.success(Self.idle.answer))
    #expect(await reader.finds("New Conversation") != nil, "\(reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func thePageSaysWhyAMacHasNoProjectToChoose() async throws {
    let app = try AppWithMac()
    #expect(await app.connects(answering: Self.old))
    try await app.tapPlus()
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds { $0.hasPrefix("Update Kage on ") } != nil, "\(reader.labels)")
    #expect(reader.element("New Conversation") != nil, "\(reader.labels)")
    #expect(!reader.labels.contains { $0.hasPrefix("attic") }, "\(reader.labels)")
  }
}

extension SessionListContent {
  /// What "New Conversation" lists: the projects of each Mac, or why it has none.
  fileprivate var choices: [String] {
    macsWithProjects.map { mac in
      let projects = mac.hasNoProjects ? MacSessions.noProjects : mac.startable.map(\.name).joined(separator: ", ")
      return "\(mac.name): \(mac.obstacle?.text ?? projects)"
    }
  }
}

extension AppWithMac {
  /// The first screen's title where a bar draws it.
  fileprivate var titles: [UILabel] {
    window.window.all(UINavigationBar.self).flatMap { $0.all(UILabel.self) }.filter { label in
      label.text == "Sessions" && !label.bounds.isEmpty
        && sequence(first: label as UIView, next: \.superview).allSatisfy { !$0.isHidden && $0.alpha > 0.01 }
    }
  }

  /// A button in a bar answers only to a tap.
  fileprivate func tapPlus() async throws {
    let reader = AccessibilityClient(window)
    let plus = try #require(await reader.finds("New Conversation"), "no way to a new conversation: \(reader.labels)")
    try #require(reader.activate(plus))
  }
}
