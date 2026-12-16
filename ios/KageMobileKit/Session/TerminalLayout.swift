import UIKit

struct TerminalLayout: Equatable {
  var fontSize: CGFloat
  var cell: CGSize

  static func fitting(
    columns: Int, width: CGFloat, displayScale: CGFloat, largestFontSize: CGFloat
  ) -> TerminalLayout {
    guard columns > 0, width > 0 else { return TerminalLayout(fontSize: 0, cell: .zero) }
    let widest = width / (CGFloat(columns) * perPoint.width)
    return sized(min(largestFontSize, widest), displayScale: displayScale)
  }

  static func sized(_ fontSize: CGFloat, displayScale: CGFloat) -> TerminalLayout {
    let height = (perPoint.height * fontSize * displayScale).rounded(.up) / displayScale
    return TerminalLayout(fontSize: fontSize, cell: CGSize(width: fontSize * perPoint.width, height: height))
  }

  private static let perPoint: CGSize = {
    let sample = UIFont.monospacedSystemFont(ofSize: 100, weight: .regular)
    let advance = ("M" as NSString).size(withAttributes: [.font: sample]).width
    return CGSize(width: advance / 100, height: sample.lineHeight / 100)
  }()
}
