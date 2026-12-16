import CoreGraphics

/// How large a session's text is shown: as large as its whole width allows, or the size the reader pinched it to.
struct TerminalZoom: Equatable {
  private var fontSize: CGFloat?

  func pinched(by scale: CGFloat, from layout: TerminalLayout, fitting fitted: TerminalLayout) -> TerminalZoom {
    let wanted = layout.fontSize * scale
    var zoom = TerminalZoom()
    if wanted > fitted.fontSize { zoom.fontSize = wanted }
    return zoom
  }

  func layout(
    columns: Int, width: CGFloat, displayScale: CGFloat, largestFontSize: CGFloat
  ) -> TerminalLayout {
    let fitted = TerminalLayout.fitting(
      columns: columns, width: width, displayScale: displayScale, largestFontSize: largestFontSize)
    guard let fontSize, fitted.fontSize > 0, fontSize > fitted.fontSize else { return fitted }
    return .sized(min(fontSize, largestFontSize), displayScale: displayScale)
  }

  static func offset(_ offset: CGPoint, keeping point: CGPoint, from old: CGSize, to new: CGSize) -> CGPoint {
    guard old.width > 0, old.height > 0 else { return offset }
    return CGPoint(
      x: (offset.x + point.x) * new.width / old.width - point.x,
      y: (offset.y + point.y) * new.height / old.height - point.y)
  }
}
