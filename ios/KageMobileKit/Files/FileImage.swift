import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An image file, decoded no larger than a screen can use.
struct FileImage: Equatable, Sendable {
  enum Outcome: Equatable, Sendable {
    case image(FileImage)
    case tooManyPixels(width: Int, height: Int)
    case notAnImage
  }

  static let longestSide = 4_096
  private static let mostDecodedBytes = 480_000_000

  let picture: CGImage
  let width: Int
  let height: Int

  static func decode(_ data: Data) -> Outcome {
    let uncached = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, uncached),
      let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), type.conforms(to: .image),
      let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, uncached) as? [CFString: Any],
      let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int,
      width > 0, height > 0
    else { return .notAnImage }
    let bytesPerPixel = bytesPerPixel(facts)
    guard width <= mostDecodedBytes / bytesPerPixel / height else {
      return .tooManyPixels(width: width, height: height)
    }
    let smaller =
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longestSide,
      ] as CFDictionary
    guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, smaller) else { return .notAnImage }
    return .image(FileImage(picture: picture, width: width, height: height))
  }

  private static func bytesPerPixel(_ facts: [CFString: Any]) -> Int {
    let isGray = facts[kCGImagePropertyColorModel] as? String == kCGImagePropertyColorModelGray as String
    let samples = isGray ? (facts[kCGImagePropertyHasAlpha] as? Bool == true ? 2 : 1) : 4
    let bytesPerSample =
      switch facts[kCGImagePropertyDepth] as? Int ?? 8 {
      case ...8: 1
      case ...16: 2
      default: 4
      }
    return max(4, samples * bytesPerSample)
  }
}
