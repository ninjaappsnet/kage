import SwiftUI

/// The conversation with Claude's card under it. The card is as high as what it says, up to its share of the room, and
/// scrolls from there on.
struct ChatAnswerRoom: Layout {
  /// The conversation keeps three tenths of the room, and less where the card would get under 360 points, as over a
  /// keyboard in large text.
  static func tallestCard(in room: CGFloat) -> CGFloat { room - min(room * 0.3, max(room - 360, 0)) }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    proposal.replacingUnspecifiedDimensions()
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    guard let conversation = subviews.first else { return }
    var bottom = bounds.maxY
    for card in subviews.dropFirst().reversed() {
      let whole = card.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
      let height = min(whole, Self.tallestCard(in: bounds.height))
      bottom -= height
      card.place(
        at: CGPoint(x: bounds.minX, y: bottom), proposal: ProposedViewSize(width: bounds.width, height: height))
    }
    conversation.place(
      at: bounds.origin,
      proposal: ProposedViewSize(width: bounds.width, height: max(bottom - bounds.minY, 0)))
  }
}
