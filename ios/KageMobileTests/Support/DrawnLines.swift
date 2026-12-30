import UIKit

@testable import KageMobileKit

extension ComposeTextView {
  /// Above its first line and below its last one the box is empty. A line that is cut leaves ink at its edge.
  private static let empty: CGFloat = 3
  /// Its scroll indicator stands at the side.
  private static let side: CGFloat = 10

  private func isInked(from top: CGFloat, to bottom: CGFloat) -> Bool {
    let scale = traitCollection.displayScale
    let image = PixelImage(size: bounds.size, scale: scale) { context in
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(CGRect(origin: .zero, size: bounds.size))
      UIGraphicsPushContext(context)
      drawHierarchy(in: CGRect(origin: .zero, size: bounds.size), afterScreenUpdates: true)
      UIGraphicsPopContext()
    }
    let area = CGRect(
      x: Self.side * scale, y: top * scale, width: (bounds.width - 2 * Self.side) * scale,
      height: (bottom - top) * scale)
    return image?.pixels(in: area).contains { $0.contains { $0 < 160 } } ?? false
  }

  /// What is drawn of its lines: nothing where they stand whole and begin with the first one.
  var wrongWithItsLines: String? {
    var wrong: [String] = []
    if !isInked(from: 0, to: bounds.height) { wrong.append("no line is drawn") }
    if isInked(from: 0, to: Self.empty) { wrong.append("a line is cut at the top") }
    if isInked(from: bounds.height - Self.empty, to: bounds.height) { wrong.append("a line is cut at the bottom") }
    if abs(contentOffset.y + adjustedContentInset.top) > 1 { wrong.append("it begins \(contentOffset.y) further down") }
    return wrong.isEmpty ? nil : "\(wrong.joined(separator: ", ")), \(bounds.height) high"
  }
}
