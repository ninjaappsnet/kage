import SwiftUI

/// The outline around the rows of the worktree a notification led to. The rows keep their own background, so their
/// words stay as readable as on a plain card.
struct WorktreeMark: View {
  static let headingColor = Color.accentColor.opacity(0.2)
  private static let width: CGFloat = 2
  let isFirst: Bool
  let isLast: Bool

  var body: some View {
    UnevenRoundedRectangle(cornerRadii: Self.corners(isFirst: isFirst, isLast: isLast), style: .continuous)
      .strokeBorder(Color.accentColor, lineWidth: Self.width)
      .padding(.top, isFirst ? 0 : -Self.width)
      .padding(.bottom, isLast ? 0 : -Self.width)
      .clipped()
      .background(
        UIDevice.current.userInterfaceIdiom == .pad ? .clear : Color(uiColor: .secondarySystemGroupedBackground))
  }

  static func corners(isFirst: Bool, isLast: Bool) -> RectangleCornerRadii {
    let (top, bottom): (CGFloat, CGFloat) = (isFirst ? 26 : 0, isLast ? 26 : 0)
    return RectangleCornerRadii(topLeading: top, bottomLeading: bottom, bottomTrailing: bottom, topTrailing: top)
  }
}
