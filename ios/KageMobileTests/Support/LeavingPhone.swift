import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

/// The whole app in a window with something of a Mac on screen, read frame by frame while it is left and opened again.
@MainActor
struct LeavingPhone {
  struct Frame {
    var isLocked: Bool
    var isPresenting: Bool
    var labels: [String]
  }

  let window: ShownWindow
  let reader: AccessibilityClient
  let store: StoreOf<AppFeature>
  let scene: AppWithMac.Scene
  /// Keeps what the app talks to.
  let bench: AnyObject
  /// Stands on screen before the app is left.
  var sign = ""

  init(_ app: AppWithMac, _ reader: AccessibilityClient? = nil) {
    (window, store, scene, bench) = (app.window, app.store, app.scene, app)
    self.reader = reader ?? AccessibilityClient(app.window)
  }

  init(_ phone: CutOffPhone) throws {
    (store, scene, bench) = (phone.store, AppWithMac.Scene(.active), phone)
    window = try ShownWindow(AppInScene(store: store, scene: scene))
    reader = AccessibilityClient(window)
  }

  var showsSign: Bool { reader.labels.contains { $0.contains(sign) } }

  func showing(_ sign: String, inMotion: Bool = false) async throws -> LeavingPhone {
    var phone = self
    phone.sign = sign
    try #require(
      await window.becomes { phone.showsSign && (inMotion || !phone.isMoving) }, "no \(sign): \(reader.labels)")
    return phone
  }

  /// The home gesture, and what is on screen in every frame of the time after it.
  func leaves(watching seconds: Double = 1.5) async -> [Frame] {
    scene.phase = .inactive
    _ = await window.becomes(within: 0.2) { false }
    scene.phase = .background
    return await frames(for: seconds) { false }
  }

  /// Every frame until what was there is there again.
  func comesBack() async -> [Frame] {
    scene.phase = .inactive
    scene.phase = .active
    return await frames(for: 10) { showsSign && !isMoving }
  }

  func frames(for seconds: Double, until isEnough: () -> Bool) async -> [Frame] {
    var frames: [Frame] = []
    _ = await window.becomes(within: seconds) {
      frames.append(now)
      return isEnough()
    }
    return frames
  }

  private var now: Frame {
    Frame(isLocked: !store.withState(\.lock.isOpen), isPresenting: presented != nil, labels: reader.labels)
  }

  private var presented: UIViewController? { window.window.rootViewController?.presentedViewController }

  private var isMoving: Bool {
    sequence(first: presented, next: { $0?.presentedViewController }).prefix { $0 != nil }
      .contains { $0?.isBeingPresented == true || $0?.isBeingDismissed == true }
  }
}
