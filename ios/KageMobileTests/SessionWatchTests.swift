import ComposableArchitecture
import CryptoKit
import Foundation
import NIOSSH
import SwiftUI
import Testing
import UIKit

@testable import KageMobile
@testable import KageMobileKit

@MainActor
@Suite(.serialized)
struct SessionWatchTests {
  private let mac: KageE2E

  init() throws { mac = try KageE2E() }

  @Test(.timeLimit(.minutes(2)))
  func openingATabShowsItsScreenThenItsOutputAndThatItEnded() async throws {
    let session = try await LiveSession(writing: [Data("\u{1B}[32mgreen\u{1B}[0m\r\nprompt $ ".utf8)])
    defer { session.removeTab() }
    let phone = try LivePhone(try await .paired())
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()), "the current screen")
    #expect(phone.lines.first == "green")
    #expect(phone.screen.picture().lines[0].cells[0].style.foreground == .palette(2))
    #expect(phone.session?.title == "live")
    #expect(phone.session?.notice == nil)
    #expect(
      !phone.sessionsSeen.contains { $0.notice?.text == "This tab has no running session on the Mac." },
      "a running tab was said to have no session while its Mac's projects were loading")

    for number in 1...3 {
      let lines = try await session.write(Data("typed \(number)\r\nanswer \(number)\r\n".utf8))
      #expect(await phone.shows(lines), "after output \(number)")
    }
    let last = phone.lines
    let report = try await session.end()
    #expect(await phone.becomes { phone.session?.notice?.text == "This session has ended." })
    #expect(phone.session?.isLive == false)
    #expect(phone.session?.hasScreen == true)
    #expect(phone.lines == last, "the last screen went away")
    #expect(report.input.isEmpty, "the session got input")
    #expect(phone.connection?.phase == .connected)
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(2)), arguments: [UIUserInterfaceStyle.light, .dark])
  func theAppShowsTheSessionBelowAReadableTitle(style: UIUserInterfaceStyle) async throws {
    let paper = "\u{1B}[48;2;20;20;20m\u{1B}[38;2;230;230;230m\u{1B}[2J\u{1B}[H"
    let session = try await LiveSession(writing: [Data((paper + "a dark session").utf8)])
    let other = try await LiveSession(writing: [Data("another".utf8)])
    defer {
      session.removeTab()
      other.removeTab()
    }
    let phone = try LivePhone(try await .paired(), screens: .shared)
    let window = try ShownWindow(
      KageMobileApp.content(phone.store).environment(\.scenePhase, .active), style: style)
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    #expect(
      await window.becomes {
        window.first(TerminalScrollView.self)?.canvas.accessibilityLabel?.hasPrefix("a dark session") == true
      })
    let terminal = try #require(window.first(TerminalScrollView.self))
    let bar = try #require(window.first(UINavigationBar.self))
    #expect(await window.becomes { bar.topItem?.title == "live" && bar.frameInWindow.minX == 0 })
    #expect(terminal.frameInWindow.minY >= bar.frameInWindow.maxY, "the session runs under its title")
    #expect(terminal.frameInWindow.width == window.window.bounds.width)

    terminal.zoom(by: 2, at: .zero)
    phone.open(other.tab)
    let connection = try #require(phone.connection)
    let first = DeviceWatchScreen(rows: 24, columns: 80, content: Data("another".utf8))
    let frame = MacConnectionFeature.WatchedFrame(watch: try #require(connection.watch), frame: .screen(first))
    phone.store.send(.projects(.macs(.element(id: connection.id, action: .frame(frame)))))
    #expect(await window.becomes { window.first(TerminalScrollView.self)?.canvas.accessibilityLabel == "another" })
    let next = try #require(window.first(TerminalScrollView.self))
    #expect(next.contentSize.width == next.bounds.width, "the next tab opened zoomed")
    try await session.end()
    try await other.end()
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(2)))
  func aTabWithoutARunningSessionSaysSoAndShowsItOnceItRuns() async throws {
    let session = try await LiveSession(writing: [Data("started".utf8)])
    defer { session.removeTab() }
    try session.showTab(isRunning: false)
    let phone = try LivePhone(try await .paired())
    phone.open(session.tab)
    let stopped = "This tab has no running session on the Mac."
    #expect(await phone.becomes { phone.connection?.snapshot != nil && phone.session?.notice?.text == stopped })
    #expect(phone.session?.hasScreen == false)
    #expect(phone.session?.isLive == false)
    #expect(phone.connection?.watchesStarted == 0)

    try session.showTab(isRunning: true)
    #expect(try await phone.shows(await session.lines(), within: 30))
    try await session.end()
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(2)))
  func aTabWhoseSessionIsGoneSaysItCannotBeShown() async throws {
    let tab = UUID().uuidString
    try LiveSession.showTab(
      MacTab(id: tab, title: "gone", surfaceID: tab, zmxSession: "supa-" + tab.lowercased()), in: mac.folder)
    defer { try? FileManager.default.removeItem(at: mac.folder.appending(path: "tabs/\(tab).json")) }
    let phone = try LivePhone(try await .paired())
    phone.open(tab)
    #expect(
      await phone.becomes {
        phone.session?.notice?.text == "Not live. The Mac couldn't show this session. Trying again…"
      })
    #expect(phone.session?.hasScreen == false)
    #expect(phone.connection?.phase == .connected)
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(2)))
  func whileTheConnectionIsDownTheLastScreenStaysAndIsMarkedNotLive() async throws {
    let session = try await LiveSession(writing: [Data("before the drop\r\n".utf8)])
    defer { session.removeTab() }
    let phone = try LivePhone(try await .paired())
    phone.open(session.tab)
    let before = try await session.lines()
    #expect(await phone.shows(before))
    let seen = phone.sessionsSeen.count

    try await mac.dropConnections()
    #expect(await phone.becomes { phone.session?.isLive == false })
    #expect(phone.session?.hasScreen == true)
    #expect(phone.session?.notice?.text.hasPrefix("Not live.") == true)
    #expect(phone.lines == before, "the last screen went away")

    let clock = ContinuousClock()
    let dropped = clock.now
    let after = try await session.write(Data("while it was down\r\n".utf8))
    #expect(await phone.shows(after), "not live again after reconnecting")
    #expect(clock.now - dropped < .seconds(5), "the first retry waits one second")
    #expect(phone.sessionsSeen.dropFirst(seen).allSatisfy { $0.hasScreen }, "the screen went away while reconnecting")
    #expect(try await phone.shows(await session.write(Data("and later".utf8))))
    #expect(try await session.end().input.isEmpty, "the session got input")
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(2)))
  func switchingBetweenTwoSessionsShowsOnlyTheOneThatIsOpen() async throws {
    let first = try await LiveSession(writing: [Data("first\r\n".utf8)])
    let second = try await LiveSession(columns: 100, rows: 30, writing: [Data("second\r\n".utf8)])
    defer {
      first.removeTab()
      second.removeTab()
    }
    let phone = try LivePhone(try await .paired())
    phone.open(first.tab)
    #expect(try await phone.shows(await first.lines()))

    phone.open(second.tab)
    #expect(phone.session?.hasScreen == false, "the first session still shows under the second's name")
    #expect(phone.screen.picture() == .empty)
    #expect(try await phone.shows(await second.lines()))
    try await first.write(Data("unseen\r\n".utf8))
    #expect(try await phone.shows(await second.write(Data("more\r\n".utf8))))
    #expect(!phone.lines.contains("unseen"))

    phone.open(first.tab)
    #expect(try await phone.shows(await first.lines()))
    #expect(phone.lines.contains("unseen"))
    phone.open(nil)
    #expect(phone.screen.picture() == .empty)
    #expect(try await first.end().input.isEmpty)
    #expect(try await second.end().input.isEmpty)
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(2)))
  func aWatchSendsNothingAfterItsRequest() async throws {
    let session = try await LiveSession(writing: [Data(TerminalCase.queries.writes.joined().utf8)])
    defer { session.removeTab() }
    let paired = try await PairedPhone.paired()
    let key = P256.Signing.PrivateKey()
    let sent = mac.folder.appending(path: "sent-\(UUID().uuidString)")
    let asked = mac.folder.appending(path: "asked-\(UUID().uuidString)")
    let script = mac.folder.appending(path: "gate-\(UUID().uuidString)")
    try Data(
      """
      case "$SSH_ORIGINAL_COMMAND" in
      "kage1 watch "*) echo "$SSH_ORIGINAL_COMMAND" >>\(asked.path); tee -a \(sent.path) | \(paired.gateCommand) ;;
      *) exec \(paired.gateCommand) ;;
      esac
      """.utf8
    ).write(to: script)
    try mac.authorize(key.publicKey, command: "exec sh \(script.path)")
    let viewKey = EnclaveKey(
      wrappedBlob: Data(), signingKey: NIOSSHPrivateKey(p256Key: key), publicKey: key.publicKey)

    let phone = try LivePhone(paired, viewKey: viewKey)
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    #expect(try await phone.shows(await session.write(Data(TerminalCase.queries.writes.joined().utf8))))
    let resized = try await session.report(resize: [90, 20])
    #expect(await phone.becomes { phone.screen.picture().columns == 90 })
    #expect(resized.size == [90, 20])
    phone.open(nil)
    phone.open(session.tab)
    #expect(await phone.becomes { phone.session?.isLive == true })
    await phone.leave()

    let request = DeviceGateRequest.watch(session: session.name).command
    #expect(try String(contentsOf: asked, encoding: .utf8) == "\(request)\n\(request)\n")
    #expect(try Data(contentsOf: sent).isEmpty, "the watch wrote to the Mac")
    #expect(try await session.end().input.isEmpty, "the session got input")
  }
}
