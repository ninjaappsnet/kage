import Testing
import UIKit

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct NewTabOpenedKeysTests {
  enum Opening {
    case tap
    case returnKey
  }

  @Test(.timeLimit(.minutes(2)), arguments: [Opening.tap, .returnKey])
  func aTabMadeByNewTabTakesTheHardwareKeyboardWhenOpenedAndNeverGetsTheOpeningKey(opening: Opening) async throws {
    if opening == .returnKey, UIDevice.current.userInterfaceIdiom != .pad {
      try Test.cancel("The list of Macs is not beside the session on this device.")
    }
    let typing = try await HostedTyping()
    let phone = typing.phone
    await phone.tapNewTab(.shell)
    let request = try #require(phone.requests.last)
    guard case .newTab(_, let made, _) = request else { throw NewTabRequestExpected(request: request) }
    await phone.after { phone.typing.answerRun(.success(.carriedOut)) }
    await phone.refresh(studio: MacSnapshot.studio().adding(tab: made.uuidString))
    let tab = ProjectsFeature.OpenTab(mac: phone.studio.id, tab: made.uuidString)
    let first = try typing.terminal()

    switch opening {
    case .tap:
      await phone.send(.projects(.tabOpened(tab)))
    case .returnKey:
      _ = first.resignFirstResponder()
      try #require(await typing.window.becomes { typing.isListFocused })
      try typing.press(.down)
      try typing.press(.down)
      try KeyPresses.hold(.enter, in: typing.window.window)
      try #require(await typing.window.becomes { phone.state.projects.openTab == tab })
    }
    let view = phone.view(phone.studio)
    let session = MacSnapshot.session(tab.tab)
    try #require(await typing.window.becomes { view.channels.contains { $0.session == session } })
    await phone.after { view.send(.screen("question")) }
    try #require(await typing.window.becomes { phone.typing.attach?.stage == .opening })
    await phone.after { phone.typing.openAttach() }
    try #require(
      await typing.window.becomes { typing.window.first(TerminalTypingView.self).map { $0 !== first } ?? false })
    try #require(await typing.window.becomes { phone.content.isReady && typing.isTerminalFocused })
    if opening == .returnKey {
      try typing.terminal().insertText("\n")
      try KeyPresses.release(.enter, in: typing.window.window)
    }
    #expect(await typing.staysSo { typing.written.isEmpty }, "\(typing.written)")
    try typing.press(.two)
    #expect(await typing.writes(["2"]), "\(typing.written)")
    #expect(phone.typing.written.last?.session == session)
  }
}

struct NewTabRequestExpected: Error { var request: DeviceGateRequest }
