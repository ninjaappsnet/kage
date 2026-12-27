import SwiftUI

/// Scrolls what gets less room than it needs. A mark at the end of the lines says that more of them lie above or below
/// for as long as they do, because the system's indicator goes by itself.
struct MarkedScroll<Content: View>: View {
  @ViewBuilder let content: Content
  @State private var outOfSight = OutOfSight()

  private struct OutOfSight: Equatable {
    var above = false
    var below = false
  }

  var body: some View {
    ViewThatFits(in: .vertical) {
      content
      ScrollView {
        content
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.trailing, MoreLinesMark.width)
      }
      .scrollIndicators(.hidden)
      .onScrollGeometryChange(for: OutOfSight.self) {
        OutOfSight(above: $0.visibleRect.minY > 1, below: $0.visibleRect.maxY < $0.contentSize.height - 1)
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

private struct MoreLinesMark: View {
  static let width: CGFloat = 24

  let symbol: String

  var body: some View {
    Image(systemName: symbol)
      .font(.footnote.weight(.bold))
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .foregroundStyle(.secondary)
      .frame(width: Self.width)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
