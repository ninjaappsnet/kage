import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ProjectsLayoutTests {
  private static let worktree = "feature/keep-the-projects-list-readable"
  private static let branch = "feature/keep-the-projects-list-readable-at-the-largest-text"

  private nonisolated static let windows = [CGSize(width: 375, height: 2400), CGSize(width: 834, height: 2400)]

  @Test(.timeLimit(.minutes(3)), arguments: windows, ["Contract Mac", "Sample-MacBook-Pro"])
  func aMacsNameBreaksBetweenWordsAndNothingOnTheFirstScreenOverlaps(window: CGSize, name: String) async throws {
    let app = try await app(window, Self.snapshot(name))
    let labels = [name, "Options for \(name)", "app, show all 2 worktrees", "All Projects, 1", "Add Mac"]
    for category in Self.categories {
      let frames = try await nothingOverlaps(labels, app, category)
      let list = try #require(app.window.window.all(UICollectionView.self).first).frameInWindow
      let size = try #require(DynamicTypeSize(category))
      let words = name.replacing("-", with: "- ").split(separator: " ").map { Self.oneLine(String($0), size) }
      let widest = words.map(\.width).max() ?? 0
      if widest <= list.width - 40 {
        let lines = words.first.map { (frames[0].height / $0.height).rounded() } ?? 0
        #expect(frames[0].width >= widest * 0.97, "\(category.rawValue): a word of \(name) is broken: \(frames[0])")
        #expect(
          lines <= CGFloat(words.count), "\(category.rawValue): \(name) takes more lines than words: \(frames[0])")
      }
    }
  }

  @Test(.timeLimit(.minutes(3)), arguments: windows)
  func nothingOnAProjectsPageOverlapsOrLeavesIt(window: CGSize) async throws {
    let app = try await app(window, Self.snapshot("Studio"))
    try await app.openPage()
    let buttons = ["New Conversation in", "Files of", "New Tab in"].map { "\($0) \(Self.worktree)" }
    for category in Self.categories {
      _ = try await nothingOverlaps([Self.worktree, Self.branch] + buttons, app, category)
    }
  }

  @Test(.timeLimit(.minutes(3)), arguments: windows)
  func atAccessibilitySizesTheLinesOfASessionStartAtOneEdgeBesideItsMark(window: CGSize) async throws {
    let app = try await app(window, Self.snapshot("Studio"))
    let reader = AccessibilityClient(app.window)
    for category in Self.categories.filter(\.isAccessibilityCategory) {
      app.window.window.traitOverrides.preferredContentSizeCategory = category
      _ = try await Self.settledFrames(["Options for Studio"], of: app, reader, category)
      let mark = try #require(await reader.finds { $0.hasPrefix("Waiting for you") }, "\(reader.labels)")
      let place = CGPoint(x: mark.accessibilityFrame.midX, y: mark.accessibilityFrame.midY)
      let list = try #require(app.window.window.all(UICollectionView.self).first)
      let cell = try #require(
        list.all(UICollectionViewCell.self).first { !$0.isHidden && $0.frameInWindow.contains(place) })
      let drawn = FileBrowsingTests.textFrames(in: cell.layer)
      let texts = drawn.filter { !$0.contains(place) }.sorted { $0.minY < $1.minY }
      let line = UIFont.preferredFont(
        forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)
      ).lineHeight
      try #require(texts.count >= 2, "\(category.rawValue): no project and title in \(texts)")
      for text in texts {
        #expect(abs(text.minX - texts[0].minX) < 1, "\(category.rawValue): \(text) starts apart from \(texts[0])")
        #expect(
          text.minX - cell.frameInWindow.minX > line * 0.8, "\(category.rawValue): \(text) runs under its mark")
      }
    }
  }

  private static let categories: [UIContentSizeCategory] = [
    .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
    .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
    .accessibilityExtraExtraExtraLarge,
  ]

  private static func snapshot(_ name: String) -> MacSnapshot {
    let title = "Keep the list of sessions readable at the largest text"
    let asking = MacSnapshot.Tab.made(title, .awaitingInput)
    let first = MacSnapshot.Worktree.made(worktree, [asking, .made("build", .busy)], branch: branch)
    return .made(name, [.made("app", [first, .made("main", [])])])
  }

  private func app(_ window: CGSize, _ snapshot: MacSnapshot) async throws -> AppWithMac {
    let app = try AppWithMac(size: window)
    let isPad = window.width >= 600
    app.window.window.traitOverrides.horizontalSizeClass = isPad ? .regular : .compact
    #expect(await app.connects(answering: snapshot))
    if isPad {
      let reader = AccessibilityClient(app.window)
      try #require(await reader.finds("No Session Open") != nil, "no sidebar beside a session")
    }
    return app
  }

  private func nothingOverlaps(
    _ labels: [String], _ app: AppWithMac, _ category: UIContentSizeCategory
  ) async throws -> [CGRect] {
    app.window.window.traitOverrides.preferredContentSizeCategory = category
    let frames = try await Self.settledFrames(labels, of: app, AccessibilityClient(app.window), category)
    let list = try #require(app.window.window.all(UICollectionView.self).last).frameInWindow
    for (index, frame) in frames.enumerated() {
      #expect(
        frame.minX >= list.minX - 0.5 && frame.maxX <= list.maxX + 0.5,
        "\(category.rawValue): \(labels[index]) \(frame) leaves the list \(list)")
      for (other, second) in zip(labels, frames).dropFirst(index + 1) {
        #expect(
          !frame.insetBy(dx: 0.5, dy: 0.5).intersects(second),
          "\(category.rawValue): \(labels[index]) \(frame) stands over \(other) \(second)")
      }
    }
    return frames
  }

  private static func oneLine(_ word: String, _ size: DynamicTypeSize) -> CGSize {
    let text = Text(word).font(.title3.bold()).fixedSize().dynamicTypeSize(size)
    return UIHostingController(rootView: text).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
  }

  private static func settledFrames(
    _ labels: [String], of app: AppWithMac, _ reader: AccessibilityClient, _ category: UIContentSizeCategory
  ) async throws -> [CGRect] {
    var frames: [CGRect] = []
    var unchanged = 0
    let isSettled = await app.window.becomes {
      let now = labels.map { reader.all($0).last?.accessibilityFrame ?? .null }
      unchanged = now == frames ? unchanged + 1 : 0
      frames = now
      return unchanged >= 20 && !now.contains(.null)
    }
    try #require(isSettled, "\(category.rawValue): the list doesn't settle: \(reader.labels)")
    return frames
  }
}
