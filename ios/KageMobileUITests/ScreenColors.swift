import XCTest

/// The colors on the screen at the time it was made.
struct ScreenColors {
  struct Color: Hashable, CustomStringConvertible {
    let parts: [Int]
    var description: String { parts.map(String.init).joined(separator: " ") }

    /// The largest difference of a part, of 255.
    func distance(to other: Color) -> Int { zip(parts, other.parts).map { abs($0 - $1) }.max() ?? 0 }

    var isDark: Bool { luminance < 0.2 }

    /// Contrast as WCAG 2 defines it, from 1 to 21.
    func contrast(to other: Color) -> Double {
      let (darker, lighter) = (min(luminance, other.luminance), max(luminance, other.luminance))
      return (lighter + 0.05) / (darker + 0.05)
    }

    private var luminance: Double {
      zip(parts, [0.2126, 0.7152, 0.0722]).reduce(0) { sum, part in
        let value = Double(part.0) / 255
        return sum + part.1 * (value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
      }
    }
  }

  private let image: UIImage

  @MainActor init() { image = XCUIScreen.main.screenshot().image }

  func color(at point: CGPoint, in frame: CGRect) -> Color {
    colors(in: CGRect(origin: point, size: CGSize(width: 0.1, height: 0.1)), of: frame).first ?? Color(parts: [])
  }

  /// How far the words in the area stand out from what most of it is filled with.
  func contrast(ofWordsIn area: CGRect, in frame: CGRect) -> Double {
    let counts = Dictionary(colors(in: area, of: frame).map { ($0, 1) }, uniquingKeysWith: +)
    guard let background = counts.max(by: { $0.value < $1.value })?.key else { return 0 }
    return counts.keys.map { $0.contrast(to: background) }.max() ?? 0
  }

  private func colors(in area: CGRect, of frame: CGRect) -> [Color] {
    let scale = image.scale * image.size.width / frame.width
    let (width, height) = (Int((area.width * scale).rounded(.up)), Int((area.height * scale).rounded(.up)))
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let context = CGContext(
      data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    guard let context else { return [] }
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: scale, y: -scale)
    UIGraphicsPushContext(context)
    image.draw(in: CGRect(x: -area.minX, y: -area.minY, width: frame.width, height: frame.height))
    UIGraphicsPopContext()
    return stride(from: 0, to: pixels.count, by: 4).map { Color(parts: pixels[$0..<$0 + 3].map(Int.init)) }
  }
}
