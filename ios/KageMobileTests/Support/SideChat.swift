import Testing
import UIKit

@testable import KageMobileKit

/// The lowest and the usual room between the title bar and the keyboard of a phone on its side, as measured on a
/// 13 mini and an iPhone 17.
nonisolated enum MeasuredRoom {
  static let bySideOfTheScreen: [CGFloat: CGFloat] = [812: 66, 874: 100]
  /// Under it the largest texts have no room for a line.
  static let forTheLargestTexts: CGFloat = 80
}

nonisolated enum SaidAboveTheBox: CaseIterable {
  case nothing
  case working
  case notLive
  case stopped

  var activity: MacSnapshot.Activity {
    switch self {
    case .nothing, .notLive: .idle
    case .working: .busy
    case .stopped: .error
    }
  }

  var beginning: String? {
    switch self {
    case .nothing: nil
    case .working: "Claude is working…"
    case .notLive: "Not live."
    case .stopped: "Claude stopped with an error."
    }
  }
}

/// The message box of the chat, or of a file Claude named, on a phone that is turned.
@MainActor
struct WrittenIn {
  let window: ShownWindow
  let box: ComposeTextView
  /// What lies on top: the window, or the file's sheet in it.
  let page: UIView
  let keyboard: ScreenKeyboard

  func element(_ label: String) -> NSObject? { element { $0 == label } }

  func element(where isWanted: (String) -> Bool) -> NSObject? {
    AccessibilityClient.elements(in: page).first { $0.accessibilityLabel.map(isWanted) == true }
  }

  func titleBar() throws -> CGRect { try #require(page.all(UINavigationBar.self).last).frameInWindow }

  /// Between the title bar and the keyboard, or the end of the screen.
  func room() throws -> ClosedRange<CGFloat> {
    let bottom = keyboard.isUp ? min(keyboard.top, window.window.bounds.height) : window.window.bounds.height
    return try titleBar().maxY...bottom
  }

  func isWhole(_ place: CGRect?) throws -> Bool {
    let room = try room()
    return place.map { $0.height > 0 && $0.minY >= room.lowerBound - 1 && $0.maxY <= room.upperBound + 1 } == true
  }

  /// The line with the cursor, where it is on the screen.
  var typedLine: CGRect? {
    box.selectedTextRange.map { box.convert(box.caretRect(for: $0.end), to: nil) }
  }

  var isTypedLineInSight: Bool {
    guard let line = typedLine, (try? isWhole(line)) == true else { return false }
    let shown = box.frameInWindow
    return line.minY >= shown.minY - 1 && line.maxY <= shown.maxY + 1
  }

  var places: String {
    let upDown = { (place: CGRect?) in place.map { "\(Int($0.minY)) to \(Int($0.maxY))" } ?? "nowhere" }
    let room = (try? room()).map { "\(Int($0.lowerBound)) to \(Int($0.upperBound))" } ?? "none"
    return "room \(room), box \(upDown(box.frameInWindow)), line \(upDown(typedLine)), "
      + "Send \(upDown(element("Send")?.accessibilityFrame))"
  }

  func rests() async {
    await window.standsStill { [box.frameInWindow.minY, box.frameInWindow.maxY, box.contentOffset.y] }
  }

  func takesTheKeyboard() async throws {
    if !box.isFirstResponder { try #require(box.becomeFirstResponder()) }
    try #require(await window.becomes { keyboard.isUp }, "no keyboard is on the screen")
    await rests()
  }

  func seesTheKeyboardGo() async -> Bool { await window.becomes(within: 3) { !keyboard.isUp } }

  /// The person puts the keyboard away.
  func putsTheKeyboardAway() async throws {
    box.resignFirstResponder()
    try #require(await window.becomes { !keyboard.isUp }, "the keyboard stays")
    await rests()
  }

  func write(_ words: String) async {
    box.selectAll(nil)
    box.insertText(words)
    _ = await window.becomes { box.text == words }
    await rests()
  }
}

extension ShownCard {
  static func chat(saying said: SaidAboveTheBox, _ size: UIContentSizeCategory = .large) async throws -> ShownCard {
    let card = try await ShownCard(answering: .withPlans(said.activity))
    try card.fillsTheScreen()
    card.use(size)
    _ = try await card.chat.box()
    if said == .notLive { card.app.mac.end() }
    if let words = said.beginning {
      try #require(await card.reader.finds { $0.contains(words) } != nil, "\(card.reader.labels.suffix(8))")
    }
    return card
  }

  /// Turns the phone and gives the message box the keyboard.
  func writesOnItsSide(
    _ place: KeyboardPlace = .onTheScreen, _ body: (WrittenIn) async throws -> Void
  ) async throws {
    let box = try await chat.box()
    try await onItsSide {
      let written = WrittenIn(
        window: app.window, box: box, page: app.window.window, keyboard: try ScreenKeyboard(staysAway: place == .away))
      if place == .onTheScreen {
        try await written.takesTheKeyboard()
      } else {
        try #require(box.becomeFirstResponder())
        await app.window.waits(1)
        try #require(!written.keyboard.isUp)
      }
      try await body(written)
    }
  }

  /// A file Claude named lies over the chat, and its message box has the keyboard.
  static func overAFile(
    _ size: UIContentSizeCategory = .large, waiting: ClaudeWaiting? = nil,
    _ body: (ShownCard, WrittenIn) async throws -> Void
  ) async throws {
    var talk = ChatPages.talk(2)
    talk.names = [2: ["/tmp/notes.txt"]]
    let card = try await ShownCard(showing: talk.page(1...2), answering: .withPlans())
    try card.fillsTheScreen()
    card.use(size)
    let (app, window) = (card.app, card.app.window)
    app.send(.projects(.namedFileTapped(.scripted("/tmp/notes.txt", on: app.paired.id, entry: ChatPages.id(row: 2)))))
    let sheet = { window.window.rootViewController?.presentedViewController }
    try #require(await window.becomes { sheet()?.view.window != nil && sheet()?.isBeingPresented == false })
    let files = app.mac.namedFiles
    try #require(await window.becomes { files.asks.count == 1 })
    files.answer(0, .success(.info(RemoteFileStatResult(kind: .file, size: 5, mtime: 0))))
    try #require(await window.becomes { files.asks.count == 2 })
    files.answer(1, .success(.contents(Data("notes".utf8))))
    if let waiting { try await card.list([], waiting: waiting) }
    try #require(await window.becomes { sheet()?.view.first(ComposeTextView.self) != nil })
    try await card.onItsSide {
      let page = try #require(sheet()?.view)
      let box = try #require(page.first(ComposeTextView.self))
      let written = WrittenIn(window: window, box: box, page: page, keyboard: try ScreenKeyboard())
      try await written.takesTheKeyboard()
      try await body(card, written)
    }
    app.send(.projects(.named(.dismiss)))
    try #require(await window.becomes { sheet() == nil })
  }
}
