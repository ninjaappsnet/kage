import SwiftUI

/// Leaves the terminal above it a least height, as long as what stands here fits into the rest.
struct BelowTheTerminal: Layout {
  static let leastTerminal: CGFloat = 40

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let bar = subviews.first else { return .zero }
    return bar.sizeThatFits(offered(to: bar, of: proposal))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let bar = subviews.first else { return }
    bar.place(at: bounds.origin, proposal: offered(to: bar, of: proposal))
  }

  /// Offered another height than it was measured with, the bar can come out taller than its place. Where it doesn't fit
  /// it gets its least form, in which the words scroll: iOS blurs only what scrolls under the title.
  private func offered(to bar: LayoutSubview, of proposal: ProposedViewSize) -> ProposedViewSize {
    guard let height = proposal.height, height.isFinite else { return proposal }
    let least = bar.sizeThatFits(ProposedViewSize(width: proposal.width, height: 0)).height
    let left = height - Self.leastTerminal
    return ProposedViewSize(width: proposal.width, height: left < least ? 0 : left)
  }
}
