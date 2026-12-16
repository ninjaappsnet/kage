import CoreGraphics
import Foundation
import ImageIO
import Testing

enum Picture {
  static func png(width: Int, height: Int, bytes: Int) throws -> Data {
    let image = try data(width: width, height: height, type: "public.png")
    return image + Data(count: bytes - image.count)
  }

  static func data(width: Int, height: Int, type: String) throws -> Data {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(red: 1, green: 0.7, blue: 0.1, alpha: 1)
    context.fillEllipse(in: CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
  }

  static func floatTIFF(side: Int, isGray: Bool) throws -> Data {
    let alpha = isGray ? CGImageAlphaInfo.none : .premultipliedLast
    let colors = try #require(CGColorSpace(name: isGray ? CGColorSpace.linearGray : CGColorSpace.extendedLinearSRGB))
    let context = try #require(
      CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 32, bytesPerRow: 0,
        space: colors,
        bitmapInfo: alpha.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, "public.tiff" as CFString, 1, nil))
    let lzw = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]] as CFDictionary
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), lzw)
    try #require(CGImageDestinationFinalize(destination))
    return data as Data
  }

  static func blackPNG(width: Int, height: Int, bitsPerPixel: Int) throws -> Data {
    let size = height * (1 + (width * bitsPerPixel + 7) / 8)
    let deflated = try NSData(data: Data(count: size)).compressed(using: .zlib) as Data
    let pixels = Data([0x78, 0x9C]) + deflated + bytes(UInt32(size % 65_521) << 16 | 1)
    let isGray = bitsPerPixel == 1
    let format = Data([isGray ? 1 : UInt8(bitsPerPixel / 3), isGray ? 0 : 2, 0, 0, 0])
    return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
      + chunk("IHDR", bytes(UInt32(width)) + bytes(UInt32(height)) + format) + chunk("IDAT", pixels)
      + chunk("IEND", Data())
  }

  private static func chunk(_ name: String, _ content: Data) -> Data {
    let body = Data(name.utf8) + content
    return bytes(UInt32(content.count)) + body + bytes(checksum(body))
  }

  private static func bytes(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }

  private static func checksum(_ data: Data) -> UInt32 {
    ~data.reduce(UInt32.max) { sum, byte in
      (0..<8).reduce(sum ^ UInt32(byte)) { sum, _ in sum & 1 == 1 ? (sum >> 1) ^ 0xEDB8_8320 : sum >> 1 }
    }
  }
}
