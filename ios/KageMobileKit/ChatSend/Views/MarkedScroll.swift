import SwiftUI

/// Scrolls what gets less room than it needs. A mark at the end of the lines says that more of them lie above or below
/// for as long as they do, because the system's indicator goes by itself.
struct MarkedScroll<Content: View>: View {
  /// Above and below the lines, and no line itself.
  var margin: CGFloat = 0
  @ViewBuilder let content: Content
  @State private var outOfSight = OutOfSight()

  private struct OutOfSight: Equatable {
    var above = false
    var below = false
  }

  var body: some View {
    ViewThatFits(in: .vertical) {
      content.padding(.vertical, margin)
      ScrollView { content.besideAMark().padding(.vertical, margin) }
        .scrollIndicators(.hidden)
        .onScrollGeometryChange(for: OutOfSight.self) { [margin] in
          OutOfSight(
            above: $0.contentOffset.y + $0.contentInsets.top > margin + 1,
            below: $0.visibleRect.maxY < $0.contentSize.height - margin - 1)
        } action: {
          outOfSight = $1
        }
        .overlay(alignment: .topTrailing) {
          if outOfSight.above { MoreLinesMark(symbol: "chevron.up") }
        }
        .overlay(alignment: .bottomTrailing) {
          if outOfSight.below { MoreLinesMark(symbol: "chevron.down") }
        }
    }
  }
}

extension View {
  /// For a ViewThatFits: it fits where `first`, with which its content begins, stands whole.
  func fits(whereWhole first: some View) -> some View {
    first
      .besideAMark()
      .hidden()
      .frame(maxHeight: .infinity, alignment: .top)
      .overlay(alignment: .top) { self }
  }

  fileprivate func besideAMark() -> some View {
    HStack(alignment: .top, spacing: 8) {
      frame(maxWidth: .infinity, alignment: .leading)
      MoreLinesMark(symbol: "chevron.down").hidden()
    }
  }
}

/// As large as the words beside it, which are why a message came back.
private struct MoreLinesMark: View {
  let symbol: String

  var body: some View {
    Image(systemName: symbol)
      .font(.footnote.weight(.bold))
      .dynamicTypeSize(...DynamicTypeSize.accessibility3)
      .foregroundStyle(.secondary)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
