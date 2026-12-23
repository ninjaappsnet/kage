import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// Views drawn one below the other with room between them, each beside a bar as high as its own frame.
@MainActor
struct DrawnInk {
  /// How far the ink of a view goes over and under its frame, in points.
  struct Row {
    let above: CGFloat
    let below: CGFloat
  }

  private(set) var rows: [Row] = []

  private static let room: CGFloat = 160
  private static let scale: CGFloat = 2
  private static let bar: CGFloat = 10

  init(of texts: [VisibleText], _ size: DynamicTypeSize, _ weight: LegibilityWeight = .regular) throws {
    let content = VStack(alignment: .leading, spacing: Self.room) {
      ForEach(texts.indices, id: \.self) { index in
        texts[index]
          .fixedSize()
          .padding(.leading, 80)
          .background(alignment: .leading) { Color.black.frame(width: Self.bar) }
      }
    }
    try self.init(drawing: content.padding(.vertical, Self.room).padding(.trailing, 80), size, weight)
    try #require(rows.count == texts.count)
  }

  private init(drawing content: some View, _ size: DynamicTypeSize, _ weight: LegibilityWeight) throws {
    let renderer = ImageRenderer(
      content: content.foregroundStyle(.black).dynamicTypeSize(size).environment(\.legibilityWeight, weight))
    renderer.scale = Self.scale
    let image = try #require(renderer.cgImage)
    let (width, height) = (image.width, image.height)
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let pixels = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    let words = Int(Self.bar * Self.scale) + 4
    let isInked = (0..<height).map { row in (words..<width).contains { pixels[row * width + $0] > 40 } }
    let isOwn = (0..<height).map { pixels[$0 * width + 4] > 40 }
    let starts = (1..<height).filter { isOwn[$0] && !isOwn[$0 - 1] }
    let half = Int(Self.room * Self.scale) / 2
    rows = starts.map { start in
      let end = (start..<height).first { !isOwn[$0] } ?? height
      let first = (max(0, start - half)..<start).first { isInked[$0] } ?? start
      let last = (end..<min(height, end + half)).last { isInked[$0] }.map { $0 + 1 } ?? end
      return Row(above: CGFloat(start - first) / Self.scale, below: CGFloat(last - end) / Self.scale)
    }
  }

  static func height(of view: some View, _ size: DynamicTypeSize, width: CGFloat) -> CGFloat {
    UIHostingController(rootView: view.dynamicTypeSize(size))
      .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
  }

  /// The texts of these whose ink leaves their row, as their characters.
  static func leaving(
    _ texts: [String], _ font: CardFont, _ size: DynamicTypeSize, _ weight: LegibilityWeight = .regular
  ) throws -> [String] {
    try stride(from: 0, to: texts.count, by: 12).flatMap { start in
      let some = Array(texts[start..<min(texts.count, start + 12)])
      return try autoreleasepool {
        let ink = try DrawnInk(of: some.map { VisibleText($0, font) }, size, weight)
        return zip(some, ink.rows).filter { $1.above > 0 || $1.below > 0 }
          .map { "\(DrawnNothing.codes($0)) by \($1.above) and \($1.below)" }
      }
    }
  }
}

extension Unicode.Scalar {
  var isAMark: Bool {
    [.nonspacingMark, .spacingMark, .enclosingMark].contains(properties.generalCategory)
  }

  /// Every combining mark of Unicode that leaves ink.
  static let marks = (UInt32(0)...0x10FFFF).compactMap(Unicode.Scalar.init).filter {
    $0.isAMark && !DrawnNothing.names($0)
  }
}
