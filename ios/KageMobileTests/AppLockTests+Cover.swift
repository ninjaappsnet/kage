import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension AppLockTests {
  enum Open: CaseIterable {
    case session
    case sheet
    case alert
    case files
    case subagents

    var text: String {
      switch self {
      case .session: "claude"
      case .sheet: "Pair with a Mac"
      case .alert: "Forget Studio?"
      case .files: "notes.txt, 1 byte"
      case .subagents: "Check the menu at every width"
      }
    }

    /// What is there again after leaving the app, which closes the names of subagents.
    var remains: String { self == .subagents ? "1 subagent" : text }

    var snapshot: MacSnapshot {
      guard self == .subagents else { return .studio() }
      var tab = MacSnapshot.Tab.made("menu", .busy)
      tab.subagents = .init([text])
      return .made([.made("app", [.made("main", [tab])])])
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: Open.allCases)
  func whatIsOpenIsCoveredAsSoonAsTheAppIsInactiveAndStaysCoveredUntilFaceIDAfterLeaving(open: Open) async throws {
    let biometrics = ScriptedBiometrics()
    let app = try AppWithMac(biometrics: biometrics)
    #expect(await app.isCovered(), "the app starts uncovered")
    #expect(await app.window.becomes { biometrics.isAsking })
    biometrics.succeed()
    #expect(await app.connects(answering: open.snapshot))
    #expect(await app.window.becomes { app.cover?.isHidden == true })
    let reader = AccessibilityClient(app.window)
    try await app.opens(open, reader)

    app.enter(.inactive)
    #expect(await app.isCovered(), "iOS would take a picture of \(open)")
    #expect(app.mac.isToldToClose == false)
    app.enter(.active)
    #expect(await app.window.becomes { app.cover?.isHidden == true }, "the app stays covered though it is open")
    #expect(await reader.finds(open.text) != nil)

    app.enter(.inactive)
    app.enter(.background)
    #expect(await app.isCovered())
    #expect(await app.window.becomes { app.showsNothing(reader) }, "\(reader.labels)")
    app.mac.end()
    app.enter(.inactive)
    app.enter(.active)
    #expect(await app.window.becomes { biometrics.isAsking })
    #expect(app.cover?.isHidden == false, "coming back uncovers the app before Face ID")
    #expect(app.showsNothing(reader), "\(reader.labels)")
    #expect(app.mac.attempts == 1)

    biometrics.fail(.notSetUp)
    let cover = AccessibilityClient(ShownWindow(showing: try #require(app.cover)))
    let unlock = try #require(await cover.finds("Unlock Kage"))
    #expect(cover.labels.contains { $0.hasPrefix("Kage opens only with Face ID or Touch ID") })
    #expect(unlock.accessibilityActivate())
    #expect(await app.window.becomes { biometrics.isAsking })
    biometrics.succeed()
    #expect(await app.window.becomes { app.cover?.isHidden == true })
    #expect(await app.window.becomes { app.mac.attempts == 2 })
    #expect(await reader.finds(open.remains) != nil, "\(open) isn't there any more")
    #expect(open != .subagents || reader.element(open.text) == nil, "the names are still open")
  }

  @Test(.timeLimit(.minutes(1)))
  func theCoverIsOpaqueOverTheWholeWindow() async throws {
    let app = try AppWithMac()
    #expect(await app.connects())
    app.enter(.inactive)
    #expect(await app.isCovered())
    let cover = try #require(app.cover)
    let shown = ShownWindow(showing: cover)
    let size = cover.bounds.size
    for point in [
      CGPoint(x: 1, y: 1), CGPoint(x: size.width - 2, y: 1), CGPoint(x: 1, y: size.height - 2),
      CGPoint(x: size.width - 2, y: size.height - 2), CGPoint(x: size.width / 2, y: size.height / 4),
    ] {
      #expect(shown.pixel(at: point).last == 255, "the cover can be seen through at \(point)")
    }
    #expect(cover.frame.contains(try #require(cover.windowScene).effectiveGeometry.coordinateSpace.bounds))
  }
}

extension AppWithMac {
  fileprivate var cover: CoverWindow? {
    window.window.windowScene?.windows.lazy.compactMap { $0 as? CoverWindow }.first { $0.covered === window.window }
  }

  /// The cover is up, above every window of the app, by the second frame.
  fileprivate func isCovered() async -> Bool {
    var frames = 0
    return await window.becomes {
      frames += 1
      return self.isCoverOnTop || frames > 2
    } && isCoverOnTop
  }

  private var isCoverOnTop: Bool {
    guard let cover, !cover.isHidden, cover.alpha == 1, let windows = cover.windowScene?.windows else { return false }
    return windows.allSatisfy { $0 is CoverWindow || $0.isHidden || $0.windowLevel < cover.windowLevel }
      && cover.windowLevel > .alert
  }

  fileprivate func opens(_ open: AppLockTests.Open, _ reader: AccessibilityClient) async throws {
    switch open {
    case .session:
      try #require(await shows(DeviceWatchScreen(rows: 24, columns: 80, content: Data("secret".utf8))))
    case .sheet: send(.projects(.addMacTapped))
    case .alert: send(.projects(.forgetTapped(paired.id)))
    case .files:
      browseFiles()
      try #require(await window.becomes { self.mac.files.asks.count == 1 })
      mac.files.list(0, "notes.txt")
    case .subagents: try #require(await reader.act("Show Subagents"))
    }
    try #require(await reader.finds(open.text) != nil, "\(reader.labels)")
  }

  fileprivate func showsNothing(_ reader: AccessibilityClient) -> Bool {
    reader.labels.isEmpty && window.first(TerminalScrollView.self) == nil
      && window.window.rootViewController?.presentedViewController == nil
  }
}
