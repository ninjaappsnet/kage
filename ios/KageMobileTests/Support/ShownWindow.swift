import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

@MainActor
final class ShownWindow {
  let window: UIWindow
  private let isOwnWindow: Bool

  init(
    _ content: some View, size: CGSize = CGSize(width: 402, height: 874), style: UIUserInterfaceStyle = .light
  ) throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    try Self.closeHostApp(in: scene)
    window = UIWindow(windowScene: scene)
    window.frame = CGRect(origin: .zero, size: size)
    window.overrideUserInterfaceStyle = style
    window.rootViewController = UIHostingController(rootView: content)
    window.isHidden = false
    window.layoutIfNeeded()
    isOwnWindow = true
  }

  init(showing window: UIWindow) { (self.window, isOwnWindow) = (window, false) }

  /// UIKit keeps a window alive while a menu in it was never closed, and the next test's keys would go to that window.
  nonisolated deinit {
    MainActor.assumeIsolated {
      guard isOwnWindow else { return }
      window.isHidden = true
      window.rootViewController = nil
    }
  }

  /// The app that hosts the tests waits for Face ID, and its cover keeps the keys from every other window.
  private static func closeHostApp(in scene: UIWindowScene) throws {
    let host = try #require((scene.delegate as? any UIWindowSceneDelegate)?.window ?? nil)
    host.rootViewController = nil
  }

  func first<Found: UIView>(_ kind: Found.Type) -> Found? { window.first(kind) }

  func pixel(at point: CGPoint) -> [UInt8] {
    let scale = window.traitCollection.displayScale
    let image = PixelImage(size: window.bounds.size, scale: scale) { context in
      UIGraphicsPushContext(context)
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      UIGraphicsPopContext()
    }
    let area = CGRect(x: (point.x * scale).rounded(), y: (point.y * scale).rounded(), width: 1, height: 1)
    return image?.pixels(in: area).first ?? []
  }

  func becomes(within seconds: Double = 10, _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    let display = DisplayFrames()
    defer { display.stop() }
    for await _ in display.frames {
      if condition() { return true }
      if ContinuousClock.now > deadline { return false }
    }
    return false
  }
}

extension UIView {
  var frameInWindow: CGRect { convert(bounds, to: nil) }
}
