import ComposableArchitecture
import SwiftUI
import Testing

@testable import KageMobileKit

/// What opening the names leaves in its place, and where the count stands among the row's words.
extension SessionSubagentsTests {
  @Test(.timeLimit(.minutes(1)), arguments: ["menu", "Why do the gates of a phone that is gone stay for two hours"])
  func theMarkAndTheTitleStayWhereTheyAreWhenTheNamesOpen(title: String) async throws {
    for activity in [MacSnapshot.Activity.busy, .awaitingInput] {
      var tab = MacSnapshot.Tab.made(title, activity)
      tab.subagents = .init(Self.names)
      let app = try AppWithMac()
      #expect(await app.connects(answering: .made([.made("app", [.made("main", [tab])])])))
      let reader = AccessibilityClient(app.window)
      let mark = try #require(SessionBench(.made([.made("app", [.made("main", [tab])])])).list.marks[title]?.spoken)
      for page in [false, true] {
        if page { try await app.openPage() }
        _ = await reader.finds("3 subagents")
        let closed = await app.window.settled { [mark, title].map { reader.element($0)?.accessibilityFrame } }
        #expect(closed.allSatisfy { $0?.isEmpty == false }, "\(reader.labels)")
        #expect(await reader.act("Show Subagents"))
        #expect(await reader.finds(Self.names[2]) != nil, "\(reader.labels)")
        let open = await app.window.settled { [mark, title].map { reader.element($0)?.accessibilityFrame } }
        for (closed, open) in zip(closed, open) {
          let moved = abs((open?.minX ?? 0) - (closed?.minX ?? 0)) + abs((open?.midY ?? 0) - (closed?.midY ?? 0))
          #expect(moved < 0.5, "\(activity) on the \(page ? "page" : "first screen")")
        }
        let name = try #require(reader.element(Self.names[0])?.accessibilityFrame)
        #expect(abs(name.minX - (closed[1]?.minX ?? 0)) < 0.5, "\(name)")
        #expect(await reader.act("Hide Subagents"))
        #expect(await app.window.becomes { reader.element(Self.names[2]) == nil })
      }
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: [DynamicTypeSize.accessibility1, .accessibility5])
  func atAccessibilitySizesTheCountAndItsNamesEndTheRow(size: DynamicTypeSize) async throws {
    let (title, branch, word, count) = ("Small screens", "feat/app", "Working", "3 subagents")
    let names = ["One", "Second", "The third"]
    for (named, isOpen, order) in [
      (nil, false, [title, branch, word]), (names, false, [title, branch, word, count]),
      (names, true, [title, branch, word, count] + names),
    ] {
      var tab = MacSnapshot.Tab.made(title, .busy)
      tab.subagents = named.map { .init($0) }
      var bench = SessionBench(.made([.made("app", [.made(branch, [tab]), .made("main", [])])]))
      let session = try #require(bench.list.macs[0].shownProjects[0].others.first)
      if isOpen { bench.state.sessionList.openSubagents = [SubagentsRow(tab: session.id)] }
      let store = Store(initialState: bench.state) { ProjectsFeature() }
      let texts = DrawnTexts()
      let row = SessionRow(session: session, isOpen: false).tabCommands(store).frame(width: 1_000)
      let window = try ShownWindow(
        texts.watching(row.dynamicTypeSize(size)), size: CGSize(width: 1_000, height: 1_400))
      try #require(await window.becomes { texts.all.count >= order.count }, "\(texts.all)")
      let drawn = texts.all.sorted { ($0.rows.first?.minY ?? 0) < ($1.rows.first?.minY ?? 0) }
      #expect(drawn.map(\.characters) == order.map(\.count), "\(isOpen ? "open" : "closed"): \(texts.all)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["main", "fix/coupon-keeps-the-old-total"], [[], ["Mac Studio"]])
  func aBranchIsWholeOrCutToSomethingOneRecognisesOrLeftOut(branch: String, others: [String]) async throws {
    let line = try #require(Self.line(Array(repeating: "Look", count: 12)))
    let least = branch.count > 7 ? "\(branch.prefix(3))…\(branch.suffix(3))" : branch
    let words = HStack(spacing: 4) {
      ForEach([least] + others, id: \.self) { word in
        Text(word)
        Text("·")
      }
      SubagentsCount(line: line)
    }
    let needed = Self.width(of: words)
    let place = SessionPlace(worktree: branch, others: others, subagents: line)
    var seen: Set<Bool> = []
    for width in stride(from: 90.0, to: 330, by: 3) where abs(width - needed) > 1 {
      let window = try ShownWindow(place.frame(width: width))
      let reader = AccessibilityClient(window)
      let count = try #require(await reader.finds(line.words))
      let shown = reader.element(branch)?.accessibilityFrame
      if let shown, abs(shown.midY - count.accessibilityFrame.midY) > 2 { continue }
      seen.insert(shown != nil)
      #expect((shown != nil) == (width > needed), "\(width), needs \(needed): \(String(describing: shown))")
      if let shown { #expect(shown.width > Self.width(of: Text(least)) - 1, "\(width): \(shown)") }
      let first = try #require(reader.labels.first.flatMap(reader.element))
      #expect(abs(first.accessibilityFrame.minX - (402 - width) / 2) < 1, "\(width): \(reader.labels)")
    }
    #expect(seen.contains(true))
    if branch == "main", !others.isEmpty { #expect(seen.contains(false)) }
  }

  private static func width(of view: some View) -> CGFloat {
    let host = UIHostingController(rootView: view.font(.caption).lineLimit(1).fixedSize())
    return host.sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width
  }
}

extension ShownWindow {
  /// The value once it stayed the same for half a second of frames.
  fileprivate func settled<Value: Equatable>(_ value: () -> Value) async -> Value {
    var (last, frames) = (value(), 0)
    _ = await becomes {
      let now = value()
      (last, frames) = (now, now == last ? frames + 1 : 0)
      return frames >= 30
    }
    return last
  }
}
