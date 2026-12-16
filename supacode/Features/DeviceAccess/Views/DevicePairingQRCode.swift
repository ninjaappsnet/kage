import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

enum DevicePairingQRCode {
  private static let quietModules: CGFloat = 4

  static func image(for text: String, side: CGFloat = 300) -> NSImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "M"
    guard let code = filter.outputImage else { return nil }
    let modules = code.extent.width
    let scale = max(1, ((side / (modules + 2 * quietModules)).rounded(.down)))
    let total = (modules + 2 * quietModules) * scale
    let canvas = CGRect(x: 0, y: 0, width: total, height: total)
    let placed = code.samplingNearest()
      .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
      .transformed(by: CGAffineTransform(translationX: quietModules * scale, y: quietModules * scale))
    let composed = placed.composited(over: CIImage(color: .white).cropped(to: canvas))
    guard let rendered = CIContext().createCGImage(composed, from: canvas) else { return nil }
    return NSImage(cgImage: rendered, size: NSSize(width: total, height: total))
  }
}
