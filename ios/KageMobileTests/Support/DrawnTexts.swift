import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// What every text of a view really drew, as SwiftUI laid it out on the screen.
@MainActor
final class DrawnTexts {
  struct Drawn {
    /// Where its rows are, in the view's own space.
    let rows: [CGRect]
    /// True for a text that draws "…" in place of its end.
    let isCut: Bool
    let characters: Int
  }

  private(set) var all: [Drawn] = []
  private var origin = CGPoint.zero

  nonisolated deinit {}

  func watching(_ view: some View) -> some View {
    view.overlayPreferenceValue(Text.LayoutKey.self) { layouts in
      GeometryReader { proxy in
        self.noting(layouts.map { Drawn($0.layout, at: proxy[$0.origin]) }, from: proxy.frame(in: .global).origin)
      }
      .allowsHitTesting(false)
    }
  }

  /// Where the last row of a text is, in the window.
  func lastRowInWindow(of index: Int) -> CGRect? {
    all[index].rows.last?.offsetBy(dx: origin.x, dy: origin.y)
  }

  private func noting(_ drawn: [Drawn], from origin: CGPoint) -> Color {
    all = drawn
    self.origin = origin
    return .clear
  }
}

extension DrawnTexts.Drawn {
  init(_ layout: Text.Layout, at origin: CGPoint) {
    rows = layout.map { $0.typographicBounds.rect.offsetBy(dx: origin.x, dy: origin.y) }
    isCut = layout.isTruncated
    characters = Set(layout.flatMap { $0.flatMap(\.characterIndices) }).count
  }
}

extension ShownCard {
  /// The same card, alone in the window and this wide, with every text of it watched.
  func watched(width: CGFloat? = nil) async throws -> DrawnTexts {
    let texts = DrawnTexts()
    let tab = try #require(app.state.projects.openTab)
    let slot = ChatAnswerSlot(
      projects: app.store.scope(state: \.projects, action: \.projects), tab: tab, onOpenTerminal: {})
    app.window.window.rootViewController = UIHostingController(rootView: texts.watching(slot.frame(width: width)))
    try #require(await app.window.becomes { !texts.all.isEmpty })
    await passes()
    return texts
  }
}
