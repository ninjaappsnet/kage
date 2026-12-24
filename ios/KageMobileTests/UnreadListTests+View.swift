import SwiftUI
import Testing
import UIKit

@testable import KageMobile
@testable import KageMobileKit

/// The whole app in a window, on two scripted Macs.
@MainActor
struct HostedNewsPhone {
  let phone: NewsPhone
  let window: ShownWindow
  let reader: AccessibilityClient

  init(_ news: MacNews, above count: Int = 0, style: UIUserInterfaceStyle = .light) async throws {
    var phone = try NewsPhone(isHosted: true)
    let others = (0..<count).map {
      MacSnapshot.Worktree(id: "/other-\($0)", name: "other \($0)", branch: nil, tabs: [])
    }
    phone.snapshot.repositories[0].worktrees.insert(contentsOf: others, at: 0)
    self.phone = phone
    let window = try ShownWindow(
      KageMobileApp.content(phone.phone.store).environment(\.scenePhase, .active), style: style)
    (self.window, reader) = (window, AccessibilityClient(window))
    let biometrics = phone.phone.biometrics
    try #require(await window.becomes { biometrics.isAsking })
    await phone.comesBack(news)
  }

  func tap(_ label: String) async throws {
    let button = try #require(await reader.finds(label), "\(label) isn't shown: \(reader.labels)")
    try #require(reader.activate(button), "\(label) can't be tapped")
  }

  func tap(where isWanted: (String) -> Bool) async throws {
    let button = try #require(await reader.finds(where: isWanted), "not shown: \(reader.labels)")
    try #require(button.accessibilityActivate())
  }

  /// Everything in the sheet's list, which has only what is on screen at a time, and back to its top.
  func labelsWhileScrolling() async throws -> Set<String> {
    let list = try #require(
      window.window.rootViewController?.presentedViewController?.view.all(UICollectionView.self).first)
    let top = -list.adjustedContentInset.top
    var seen = Set(reader.labels)
    var isAtTheEnd = false
    for _ in 0..<20 where !isAtTheEnd {
      let end = max(top, list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height)
      list.contentOffset.y = min(list.contentOffset.y + 200, end)
      isAtTheEnd = list.contentOffset.y > end - 1
      _ = await window.becomes(within: 1) { false }
      seen.formUnion(reader.labels)
    }
    list.contentOffset.y = top
    _ = await window.becomes(within: 1) { false }
    return seen
  }
}

extension UnreadListTests {
  @Test(.timeLimit(.minutes(2)), arguments: [UIUserInterfaceStyle.light, .dark])
  func theWorktreeOfANotificationStandsOutInLightAndDarkAndAfterChangingBetweenThem(
    style: UIUserInterfaceStyle
  ) async throws {
    let news = MacNews.unread([MacNews.notification(UUID(), tab: nil, body: "Finished")])
    let app = try await HostedNewsPhone(news, above: 1, style: style)
    func color(of row: String, at column: CGFloat) throws -> [Int] {
      let frame = try #require(app.reader.element(row)).accessibilityFrame
      return try app.window.pixel(at: CGPoint(x: column, y: frame.midY)).prefix(3).map(Int.init)
    }
    func edgeStandsOutBy() throws -> Int {
      try zip(color(of: own, at: edge), color(of: plain, at: edge)).map { abs($0 - $1) }.max() ?? 0
    }
    let (own, plain) = ("New Conversation in main", "New Conversation in other 0")
    let (edge, inside): (CGFloat, CGFloat) = (17, 26)
    try await app.openPage()
    try #require(await app.reader.finds(own) != nil)
    #expect(await app.window.becomes { (try? edgeStandsOutBy()) == 0 })
    try await app.leavePage()
    try await app.tap("1 unread notification")
    try await app.tap { $0.contains("Finished") }
    _ = await app.window.becomes { app.window.window.rootViewController?.presentedViewController == nil }
    try #require(await app.reader.finds(own) != nil, "\(app.reader.labels)")
    for shown in [style, style == .dark ? .light : .dark] {
      app.window.window.overrideUserInterfaceStyle = shown
      let backgrounds = shown == .dark ? 0..<64 : 192..<256
      _ = await app.window.becomes { (try? color(of: plain, at: inside))?.allSatisfy(backgrounds.contains) == true }
      let (marked, other) = try (color(of: own, at: inside), color(of: plain, at: inside))
      #expect(other.allSatisfy(backgrounds.contains) && marked == other, "\(marked) beside \(other)")
      let difference = try edgeStandsOutBy()
      #expect(difference > 100, "the edge stands out by \(difference) of 255")
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func openingANotificationWhoseTabIsGoneScrollsToItsWorktree() async throws {
    let app = try await HostedNewsPhone(.unread([MacNews.notification(UUID(), tab: nil, body: "Finished")]), above: 40)
    try await app.tap("1 unread notification")
    try await app.tap { $0.contains("Finished") }
    #expect(
      await app.window.becomes {
        app.reader.all("main").contains {
          $0.accessibilityTraits.contains(.selected) && app.window.window.bounds.contains($0.accessibilityFrame)
        }
      }, "\(app.reader.labels)")
  }

  @Test(.timeLimit(.minutes(2)))
  func theEntryAtTheTopCountsWhatIsUnreadOpensTheListAndIsGoneWhenNothingIs() async throws {
    let (tab, gone) = (UUID(), UUID())
    let app = try await HostedNewsPhone(
      .unread(
        [
          MacNews.notification(tab, tab: MacSnapshot.secondTab, body: "Shall I go on?", at: 2),
          MacNews.notification(gone, tab: nil, title: "codex", body: "Finished"),
        ], count: 4))
    let entry = try #require(await app.reader.finds("4 unread notifications"), "\(app.reader.labels)")
    let mac = try #require(app.reader.element("Options for Studio"))
    #expect(entry.accessibilityFrame.maxY <= mac.accessibilityFrame.minY)

    try await app.tap("4 unread notifications")
    let first = try #require(await app.reader.finds { $0.contains("Shall I go on?") }, "\(app.reader.labels)")
    #expect(first.accessibilityLabel?.contains("Claude Code") == true)
    #expect(first.accessibilityLabel?.contains("app · main · zsh") == true)
    let second = try #require(await app.reader.finds { $0.contains("Finished") })
    #expect(first.accessibilityFrame.maxY <= second.accessibilityFrame.minY)
    #expect(await app.reader.finds("2 more unread in app · main") != nil)

    try await app.tap { $0.contains("Finished") }
    #expect(await app.window.becomes { app.phone.projects.unread.worktree == app.phone.studio })
    #expect(await app.window.becomes { app.window.window.rootViewController?.presentedViewController == nil })
    #expect(
      await app.window.becomes {
        app.reader.all("main").contains { $0.accessibilityTraits.contains(.selected) }
      }, "its worktree isn't marked")

    try await app.leavePage()
    try await app.tap("4 unread notifications")
    try await app.tap { $0.contains("Shall I go on?") }
    #expect(await app.window.becomes { app.phone.projects.openTab == app.phone.phone.tab(.second) })
    await app.phone.phone.show(.list)

    await app.phone.reports(.nothing)
    #expect(await app.window.becomes { !app.reader.labels.contains { $0.contains("unread notification") } })
  }
}

extension UnreadListTests {
  @Test(.timeLimit(.minutes(2)))
  func moreThanAHandfulOfUnreadNotificationsAreAllShown() async throws {
    let news = (1...8).map { MacNews.notification(UUID(), tab: nil, body: "Number \($0).", at: Double($0)) }
    let app = try await HostedNewsPhone(.unread(news))
    try await app.tap("8 unread notifications")
    _ = await app.reader.finds { $0.contains("Number 8.") }
    let labels = try await app.labelsWhileScrolling()
    let seen = Set((1...8).filter { number in labels.contains { $0.contains("Number \(number).") } })
    #expect(seen == Set(1...8), "\(labels)")
  }

  @Test(arguments: [
    ("See [github.com/kage/pull/12](https://example.invalid/phish)", "See github.com/kage/pull/12"),
    ("[Call](tel:+900123) **now**", "Call now"), ("[Map](maps://?q=x)", "Map"),
    ("bare https://example.invalid/x", "bare https://example.invalid/x"),
    ("<https://example.invalid/x> `code`", "https://example.invalid/x code"),
    ("![picture](https://example.invalid/x.png)", "picture"), ("a\n\nb [c", "a\n\nb [c"),
  ])
  func linksInANotificationAreOnlyTheirText(body: String, text: String) {
    let styled = UnreadContent.styled(body)
    #expect(String(styled.characters) == text)
    #expect(styled.runs.allSatisfy { $0.link == nil && $0.imageURL == nil }, "\(styled)")
  }

  @Test(.timeLimit(.minutes(2)))
  func aLinkInANotificationCannotBeTappedByItself() async throws {
    let body = "Open [github.com/kage/pull/12](https://example.invalid/phish)"
    let app = try await HostedNewsPhone(.unread([MacNews.notification(UUID(), tab: nil, body: body)]))
    try await app.tap("1 unread notification")
    let row = try #require(await app.reader.finds { $0.contains("github.com/kage/pull/12") }, "\(app.reader.labels)")
    #expect(!row.accessibilityTraits.contains(.link))
    #expect(row.accessibilityCustomActions?.map(\.name) == ["Mark as Read"])
  }
}
