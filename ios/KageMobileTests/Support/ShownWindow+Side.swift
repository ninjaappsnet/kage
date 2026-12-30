import Testing
import UIKit

@testable import KageMobileKit

extension Trait where Self == ConditionTrait {
  /// For a test that turns the phone: an iPad's window turns only with the device.
  static var onAPhone: Self { .enabled("a phone") { await UIDevice.current.userInterfaceIdiom == .phone } }
}

extension ShownWindow {
  func waits(_ seconds: Double) async { _ = await becomes(within: seconds) { false } }

  /// Until none of these places changed in so many frames.
  func standsStill(for wanted: Int = 20, _ places: () -> [CGFloat]) async {
    var (last, frames) = ([CGFloat](), 0)
    _ = await becomes(within: 5) {
      let now = places()
      frames = now == last ? frames + 1 : 0
      last = now
      return frames >= wanted
    }
  }

  func fillsTheScreen() throws {
    window.frame = try #require(window.windowScene).effectiveGeometry.coordinateSpace.bounds
  }

  /// UIKit refuses for a moment after another window was shown, so it is asked until the phone turns.
  func turn(to orientation: UIInterfaceOrientationMask, waitsForItsEnd: Bool = true) async throws {
    let scene = try #require(window.windowScene)
    var (hasTurned, problem) = (false, "no reason")
    for _ in 0..<15 where !hasTurned {
      scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { problem = "\($0)" }
      hasTurned = await becomes(within: 1) {
        let screen = scene.effectiveGeometry.coordinateSpace.bounds
        return (screen.width > screen.height) == (orientation != .portrait)
      }
    }
    try #require(hasTurned, "the phone didn't turn: \(problem)")
    try fillsTheScreen()
    if waitsForItsEnd { try #require(await becomes { !isTurning }, "the turn doesn't end") }
  }

  /// A keyboard asked for before it is over is announced without a height.
  var isTurning: Bool { window.layer.animationKeys()?.isEmpty == false }

  /// Turns the phone on its side, and upright again whatever happens.
  func onItsSide(_ body: () async throws -> Void) async throws {
    try await turn(to: .landscapeRight)
    do {
      try await body()
    } catch {
      try await turn(to: .portrait)
      throw error
    }
    try await turn(to: .portrait)
  }
}
