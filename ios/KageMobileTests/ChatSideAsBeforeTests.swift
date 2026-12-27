import Testing
import UIKit

@testable import KageMobileKit

nonisolated private enum Way: String {
  case upright = "upright, keyboard on the screen"
  case turned = "on its side, keyboard on the screen"
  case turnedWithHardware = "on its side, hardware keyboard"
  case turnedAndQuiet = "on its side, keyboard down"

  /// Only turning an iPad itself turns its windows, so the suite runs once more there with the device turned.
  @MainActor static var ofThisDevice: [Way] {
    guard UIDevice.current.userInterfaceIdiom == .pad else { return [.upright, .turnedWithHardware, .turnedAndQuiet] }
    let isTurned = ProcessInfo.processInfo.environment["KAGE_DEVICE_TURNED"] != nil
    return isTurned ? [.turned, .turnedWithHardware] : [.upright]
  }
}

nonisolated enum StatusBefore: String, CaseIterable {
  case none
  case working
  case notLive

  var beginning: String? {
    switch self {
    case .none: nil
    case .working: "Claude is working"
    case .notLive: "Not live"
    }
  }
}

nonisolated private enum Sizes {
  static let measured: [(String, UIContentSizeCategory)] = [
    ("L", .large), ("xxxL", .extraExtraExtraLarge), ("AX5", .accessibilityExtraExtraExtraLarge),
  ]
}

/// What isn't about writing in the chat on a phone on its side stands where it stood before.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatSideAsBeforeTests {
  private nonisolated static func isPhone() async -> Bool { await UIDevice.current.userInterfaceIdiom == .phone }

  @Test(.timeLimit(.minutes(5)), arguments: StatusBefore.allCases)
  func theChatIsLaidOutAsBefore(_ status: StatusBefore) async throws {
    for way in Way.ofThisDevice {
      let card = try await ShownCard(answering: .withPlans(status == .working ? .busy : .idle))
      try card.fillsTheScreen()
      let box = try await card.chat.box()
      if status == .notLive { card.app.mac.end() }
      if let words = status.beginning {
        try #require(await card.reader.finds { $0.contains(words) } != nil, "\(card.reader.labels)")
      }
      let compare = { try await Self.comparesTheChat(card, box, way, status) }
      if UIDevice.current.userInterfaceIdiom == .pad {
        let screen = card.app.window.window.bounds
        try #require((screen.width > screen.height) == (way != .upright), "the iPad isn't turned: \(screen)")
        try await compare()
      } else if way == .upright {
        try await compare()
      } else {
        try await card.onItsSide(compare)
      }
    }
  }

  private static func comparesTheChat(
    _ card: ShownCard, _ box: ComposeTextView, _ way: Way, _ status: StatusBefore
  ) async throws {
    let keyboard = try ScreenKeyboard(staysAway: way == .turnedWithHardware)
    if way != .turnedAndQuiet {
      try #require(box.becomeFirstResponder())
      if way != .turnedWithHardware { try #require(await card.app.window.becomes { keyboard.isUp }, "no keyboard") }
    }
    for (size, category) in Sizes.measured {
      card.use(category)
      for (lines, words) in [("one line", "Shorter, please"), ("four lines", "one\ntwo\nthree\nfour")] {
        card.app.send(.projects(.draftChanged(try #require(card.app.state.projects.openTab), words)))
        try #require(await card.app.window.becomes { box.text == words })
        await card.app.window.waits(0.5)
        await card.rests()
        #expect(keyboard.isUp == (way == .upright || way == .turned))
        let name = "chat, \(way.rawValue), \(status.rawValue), \(size), \(lines)"
        let label = card.reader.labels.first { label in status.beginning.map(label.contains) == true }
        let window = card.app.window.window
        let hasABar = way == .turnedWithHardware && UIDevice.current.userInterfaceIdiom == .pad
        let down = hasABar ? try PlacesBefore.barIsLower(under: box.frameInWindow, name, on: window) : 0
        try PlacesBefore.isWhereItWas("box", box.frameInWindow, name, on: window, down: down)
        try PlacesBefore.isWhereItWas("Send", card.frame("Send"), name, on: window, down: down)
        try PlacesBefore.isWhereItWas("status", label.flatMap(card.frame), name, on: window, down: down)
      }
    }
  }

  @Test(.timeLimit(.minutes(3)), .enabled("a phone") { await isPhone() })
  func aNewConversationOnAPhoneOnItsSideIsAsBefore() async throws {
    for (size, category) in Sizes.measured {
      let app = try AppWithMac()
      app.window.window.makeKeyAndVisible()
      try #require(await app.connects(answering: .thatStartsClaude()))
      let projects = try #require(app.state.projects.macs.first?.snapshot?.repositories)
      try await app.openPage(try #require(projects.first { $0.name == "notes" }).id)
      try await app.tap("New Conversation in notes")
      let page = { app.window.window.rootViewController?.presentedViewController?.view }
      try #require(await app.window.becomes { page()?.first(ComposeTextView.self) != nil })
      app.window.window.traitOverrides.preferredContentSizeCategory = category
      let box = try #require(page()?.first(ComposeTextView.self))
      box.resignFirstResponder()
      await app.window.waits(1)
      try await app.window.onItsSide {
        try await Self.types("Shorter, please", in: box, app.window)
        let send = AccessibilityClient.elements(in: try #require(page())).first { $0.accessibilityLabel == "Send" }
        let name = "new conversation, \(size)"
        try PlacesBefore.isWhereItWas("box", box.frameInWindow, name, on: app.window.window)
        try PlacesBefore.isWhereItWas("Send", send?.accessibilityFrame, name, on: app.window.window)
      }
    }
  }

  @Test(.timeLimit(.minutes(3)), .enabled("a phone") { await isPhone() })
  func theTerminalOnAPhoneOnItsSideIsAsBefore() async throws {
    for (size, category) in Sizes.measured {
      let typing = try await HostedTyping()
      typing.window.window.traitOverrides.preferredContentSizeCategory = category
      try await typing.window.onItsSide {
        let box = try typing.composeBar()
        try await Self.types("Shorter, please", in: box, typing.window)
        let name = "terminal, \(size)"
        let send = AccessibilityClient(typing.window).element("Send")
        let screen = typing.window.first(TerminalScrollView.self)?.frameInWindow
        try PlacesBefore.isWhereItWas("box", box.frameInWindow, name, on: typing.window.window)
        try PlacesBefore.isWhereItWas("Send", send?.accessibilityFrame, name, on: typing.window.window)
        try PlacesBefore.isWhereItWas("terminal", screen, name, on: typing.window.window)
      }
    }
  }

  private static func types(_ words: String, in box: ComposeTextView, _ window: ShownWindow) async throws {
    let keyboard = try ScreenKeyboard()
    if !box.isFirstResponder { try #require(box.becomeFirstResponder()) }
    try #require(await window.becomes { keyboard.isUp }, "no keyboard")
    for letter in words { box.insertText(String(letter)) }
    await window.waits(0.5)
    await window.standsStill { [box.frameInWindow.minY, box.frameInWindow.maxY] }
  }
}
