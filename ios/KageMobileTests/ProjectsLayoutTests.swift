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
  func aMacsNameBreaksBetweenWordsAndNothingInTheProjectsListOverlaps(window: CGSize, name: String) async throws {
    let app = try AppWithMac(size: window)
    let isPad = window.width >= 600
    app.window.window.traitOverrides.horizontalSizeClass = isPad ? .regular : .compact
    var snapshot = MacSnapshot.studio(name: name)
    snapshot.repositories[0].worktrees[0].name = Self.worktree
    snapshot.repositories[0].worktrees[0].branch = Self.branch
    snapshot.repositories[0].worktrees[0].path = "/app"
    #expect(await app.connects(answering: snapshot))
    let reader = AccessibilityClient(app.window)
    if isPad { try #require(await reader.finds("No Session Open") != nil, "no sidebar beside a session") }

    let labels = [
      name, "Options for \(name)", Self.worktree, Self.branch, "Files of \(Self.worktree)",
      "New Tab in \(Self.worktree)",
    ]
    for category: UIContentSizeCategory in [
      .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
      .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
      .accessibilityExtraExtraExtraLarge,
    ] {
      app.window.window.traitOverrides.preferredContentSizeCategory = category
      let frames = try await Self.settledFrames(labels, of: app, reader, category)
      let list = try #require(app.window.window.all(UICollectionView.self).first).frameInWindow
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
  func atAccessibilitySizesAWorktreesLinesStartAtOneEdgeBesideItsIcons(window: CGSize) async throws {
    let app = try AppWithMac(size: window)
    let isPad = window.width >= 600
    app.window.window.traitOverrides.horizontalSizeClass = isPad ? .regular : .compact
    var snapshot = MacSnapshot.studio()
    snapshot.repositories[0].worktrees[0].name = Self.branch
    snapshot.repositories[0].worktrees[0].branch = Self.branch
    snapshot.repositories[0].worktrees[0].path = "/app"
    #expect(await app.connects(answering: snapshot))
    let reader = AccessibilityClient(app.window)

    for category: UIContentSizeCategory in [
      .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
      .accessibilityExtraExtraExtraLarge,
    ] {
      app.window.window.traitOverrides.preferredContentSizeCategory = category
      let files = try await Self.settledFrames(["Files of \(Self.branch)"], of: app, reader, category)[0]
      let list = try #require(app.window.window.all(UICollectionView.self).first)
      let cell = try #require(
        list.all(UICollectionViewCell.self).first {
          !$0.isHidden && $0.frameInWindow.contains(CGPoint(x: files.midX, y: files.midY))
        })
      let texts = FileBrowsingTests.textFrames(in: cell.layer).sorted { $0.minY < $1.minY }
      let line = UIFont.preferredFont(
        forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)
      ).lineHeight
      try #require(texts.count >= 2, "\(category.rawValue): no name and Files in \(texts)")
      for text in texts {
        #expect(abs(text.minX - texts[0].minX) < 1, "\(category.rawValue): \(text) starts apart from \(texts[0])")
        #expect(
          text.minX - cell.frameInWindow.minX > line * 0.8, "\(category.rawValue): \(text) runs under its icon")
      }
    }
  }

  private static func oneLine(_ word: String, _ size: DynamicTypeSize) -> CGSize {
    let text = Text(word).font(.headline).fixedSize().dynamicTypeSize(size)
    return UIHostingController(rootView: text).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
  }

  private static func settledFrames(
    _ labels: [String], of app: AppWithMac, _ reader: AccessibilityClient, _ category: UIContentSizeCategory
  ) async throws -> [CGRect] {
    var frames: [CGRect] = []
    var unchanged = 0
    let isSettled = await app.window.becomes {
      let now = labels.map { reader.element($0)?.accessibilityFrame ?? .null }
      unchanged = now == frames ? unchanged + 1 : 0
      frames = now
      return unchanged >= 20 && !now.contains(.null)
    }
    try #require(isSettled, "\(category.rawValue): the list doesn't settle: \(reader.labels)")
    return frames
  }
}
