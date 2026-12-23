import ComposableArchitecture
import Testing
import UIKit

@testable import KageMobileKit

/// The alerts of the projects list as the device shows them while the notification settings or the pairing sheet cover
/// the projects.
@MainActor
@Suite(.serialized)
struct AlertOverSheetsTests {
  enum Sheet: CaseIterable {
    case notificationSettings
    case pairing
  }

  @Test(.timeLimit(.minutes(1)), arguments: Sheet.allCases)
  func anAlertIsShownOverTheSheet(_ sheet: Sheet) async throws {
    let shown = try await ShownSheet(sheet)
    try await shown.open()
    shown.askToForget()
    await shown.app.clock.advance(by: AlertQueue.screenGap)
    #expect(await shown.app.window.becomes { shown.isAsking(from: shown.sheet) }, "it isn't over the sheet")
    #expect(await shown.reader.finds("Forget Studio?") != nil, "\(shown.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: Sheet.allCases)
  func anAlertOnScreenIsShownAgainOverASheetThatOpensAndOnceItCloses(_ sheet: Sheet) async throws {
    let shown = try await ShownSheet(sheet)
    shown.askToForget()
    try #require(await shown.app.window.becomes { shown.isAsking(from: shown.root) }, "it doesn't ask")
    try await shown.open()
    await shown.app.clock.advance(by: AlertQueue.screenGap)
    #expect(await shown.app.window.becomes { shown.isAsking(from: shown.sheet) }, "it isn't over the sheet")
    shown.close()
    try #require(await shown.app.window.becomes { shown.root?.presentedViewController == nil }, "the sheet stays")
    await shown.app.clock.advance(by: AlertQueue.screenGap)
    #expect(await shown.app.window.becomes { shown.isAsking(from: shown.root) }, "it isn't shown again")
    #expect(await shown.reader.finds("Forget Studio?") != nil, "\(shown.reader.labels)")
  }
}

@MainActor
private struct ShownSheet {
  let app: AppWithMac
  let reader: AccessibilityClient
  let kind: AlertOverSheetsTests.Sheet

  init(_ kind: AlertOverSheetsTests.Sheet) async throws {
    self.kind = kind
    app = try AppWithMac()
    reader = AccessibilityClient(app.window)
    app.window.window.makeKeyAndVisible()
    try #require(await app.connects())
  }

  var root: UIViewController? { app.window.window.rootViewController }
  var sheet: UIViewController? {
    root?.presentedViewController.flatMap { $0 is UIAlertController ? nil : $0 }
  }

  func askToForget() { app.send(.projects(.forgetTapped(app.paired.id))) }

  func isAsking(from controller: UIViewController?) -> Bool {
    guard let alert = controller?.presentedViewController as? UIAlertController else { return false }
    return alert.title == "Forget Studio?" && !alert.isBeingPresented
  }

  func open() async throws {
    switch kind {
    case .notificationSettings: app.send(.projects(.push(.settingsShown(app.paired.id))))
    case .pairing: app.send(.projects(.addMacTapped))
    }
    try #require(
      await app.window.becomes { sheet?.view.window != nil && sheet?.isBeingPresented == false }, "no sheet opens")
  }

  func close() {
    switch kind {
    case .notificationSettings: app.send(.projects(.push(.settingsShown(nil))))
    case .pairing: app.send(.addingMacChanged(false))
    }
  }
}
