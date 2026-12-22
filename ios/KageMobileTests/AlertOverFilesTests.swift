import ComposableArchitecture
import Testing
import UIKit

@testable import KageMobileKit

/// The alerts of the projects list as the device shows them while a file or folder covers the projects.
@MainActor
@Suite(.serialized)
struct AlertOverFilesTests {
  enum Files: CaseIterable {
    case ofAChat
    case ofAWorktree
  }

  @Test(.timeLimit(.minutes(1)), arguments: Files.allCases)
  func anAlertIsShownOverTheFiles(_ files: Files) async throws {
    let shown = try await ShownFiles(files)
    try await shown.open()
    shown.askToForget()
    await shown.app.clock.advance(by: AlertQueue.screenGap)
    #expect(await shown.app.window.becomes { shown.isAsking(from: shown.sheet) }, "it isn't over the files")
    #expect(await shown.reader.finds("Forget Studio?") != nil, "\(shown.reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)), arguments: Files.allCases)
  func anAlertOnScreenIsShownAgainOverFilesThatOpenAndOnceTheyClose(_ files: Files) async throws {
    let shown = try await ShownFiles(files)
    shown.askToForget()
    try #require(await shown.app.window.becomes { shown.isAsking(from: shown.root) }, "it doesn't ask")
    try await shown.open()
    await shown.app.clock.advance(by: AlertQueue.screenGap)
    #expect(await shown.app.window.becomes { shown.isAsking(from: shown.sheet) }, "it isn't over the files")
    shown.close()
    try #require(await shown.app.window.becomes { shown.root?.presentedViewController == nil }, "the files stay")
    await shown.app.clock.advance(by: AlertQueue.screenGap)
    #expect(await shown.app.window.becomes { shown.isAsking(from: shown.root) }, "it isn't shown again")
    #expect(await shown.reader.finds("Forget Studio?") != nil, "\(shown.reader.labels)")
  }
}

@MainActor
private struct ShownFiles {
  let chat: ShownChat
  let files: AlertOverFilesTests.Files

  init(_ files: AlertOverFilesTests.Files) async throws {
    self.files = files
    chat = try await ShownChat(showing: ChatPages.talk(2).page(1...2))
    if files == .ofAWorktree {
      app.send(.projects(.tabOpened(nil)))
      try #require(await app.window.becomes { app.state.projects.openTab == nil })
    }
  }

  var app: AppWithMac { chat.app }
  var reader: AccessibilityClient { chat.reader }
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
    switch files {
    case .ofAChat: app.send(.projects(.namedFileTapped(.scripted("/tmp/out", on: app.paired.id))))
    case .ofAWorktree: app.browseFiles()
    }
    try #require(
      await app.window.becomes { sheet?.view.window != nil && sheet?.isBeingPresented == false }, "no files open")
  }

  func close() {
    switch files {
    case .ofAChat: app.send(.projects(.named(.dismiss)))
    case .ofAWorktree: app.send(.projects(.files(.dismiss)))
    }
  }
}
