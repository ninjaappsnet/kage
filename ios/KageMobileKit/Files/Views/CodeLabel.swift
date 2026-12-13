import SwiftUI
import UIKit

struct CodeLabel: UIViewRepresentable {
  let text: String
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  static func make() -> UILabel {
    let label = UILabel()
    label.numberOfLines = 0
    label.lineBreakMode = .byCharWrapping
    label.font = font
    return label
  }

  func makeUIView(context: Context) -> UILabel { Self.make() }

  func updateUIView(_ label: UILabel, context: Context) {
    label.text = text
    label.font = Self.font
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView label: UILabel, context: Context) -> CGSize? {
    guard let width = proposal.width, width > 0, width.isFinite else { return nil }
    return CGSize(
      width: width, height: label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
  }

  fileprivate static var font: UIFont {
    .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
  }
}

struct LineNumber: UIViewRepresentable {
  let number: Int
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  func makeUIView(context: Context) -> LineNumberLabel {
    let label = LineNumberLabel()
    label.textColor = .secondaryLabel
    return label
  }

  func updateUIView(_ label: LineNumberLabel, context: Context) {
    label.text = String(number)
    label.font = CodeLabel.font
  }
}

final class LineNumberLabel: UILabel {
  nonisolated deinit {}
}
