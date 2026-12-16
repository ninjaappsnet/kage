import UIKit

extension TerminalSize {
  static let fewestRows = 10
  static let fewestColumns = 40

  /// The rows and columns that fill the area with footnote-sized text, never so few that programs can't be used.
  init(filling area: CGSize, _ traits: UITraitCollection) {
    let wanted = TerminalLayout.sized(Self.textSize(.footnote, traits), displayScale: traits.displayScale)
    columns = max(Self.fewestColumns, Int(area.width / wanted.cell.width))
    let shown = TerminalLayout.fitting(
      columns: columns, width: area.width, displayScale: traits.displayScale,
      largestFontSize: Self.textSize(.body, traits))
    rows = shown.cell.height > 0 ? max(Self.fewestRows, Int(area.height / shown.cell.height)) : Self.fewestRows
  }

  private static func textSize(_ style: UIFont.TextStyle, _ traits: UITraitCollection) -> CGFloat {
    UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).pointSize
  }
}
