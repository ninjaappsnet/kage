import SwiftUI

/// Leaves the terminal above it a least height, as long as what stands here fits into the rest.
struct BelowTheTerminal: Layout {
  static let leastTerminal: CGFloat = 40

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let bar = subviews.first else { return .zero }
    guard let height = proposal.height, height.isFinite else { return bar.sizeThatFits(proposal) }
    let least = bar.sizeThatFits(ProposedViewSize(width: proposal.width, height: 0)).height
    let offered = max(least, height - Self.leastTerminal)
    return bar.sizeThatFits(ProposedViewSize(width: proposal.width, height: offered))
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
  }
}
