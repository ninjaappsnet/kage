import SwiftUI

/// Gives its one subview the width it asks for, or the room there is when that is less.
struct NoWiderThanItsContent: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let content = subviews.first else { return .zero }
    let wanted = content.sizeThatFits(.unspecified)
    return CGSize(width: min(wanted.width, proposal.width ?? wanted.width), height: wanted.height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
  }
}
