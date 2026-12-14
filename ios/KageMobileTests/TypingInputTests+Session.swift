import Foundation
import Testing

@testable import KageMobileKit

extension TypingInputTests {
  @Test(.timeLimit(.minutes(2)), arguments: programs)
  func aTabOpenedLateSendsWhatTheProgramAskedFor(_ program: Program) async throws {
    let session = try await LiveSession(writing: [Data(program.modes.utf8), Data("ready".utf8)])
    defer { session.removeTab() }
    let viewer = try await GateViewer(of: session)
    #expect(try await viewer.shows(await session.lines()))
    try await Self.expectArrival(of: program.keystrokes, in: session, from: viewer.screen)
    await viewer.leave()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(2)), arguments: programs)
  func aTabOpenedEarlyFollowsTheProgramsModes(_ program: Program) async throws {
    let session = try await LiveSession(writing: [Data("ready ".utf8)])
    defer { session.removeTab() }
    let viewer = try await GateViewer(of: session)
    #expect(try await viewer.shows(await session.lines()))
    #expect(try await viewer.shows(await session.write(Data((program.modes + "set").utf8))))
    try await Self.expectArrival(of: program.keystrokes, in: session, from: viewer.screen)
    await viewer.leave()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(2)))
  func aProgramThatLeavesAfterTheTabOpenedLeavesItsKeysBehind() async throws {
    let program = "shell $ \u{1B}[?1049h\u{1B}[>1u\u{1B}[?1h\u{1B}[?2004hfull screen"
    let session = try await LiveSession(writing: [Data(program.utf8)])
    defer { session.removeTab() }
    let viewer = try await GateViewer(of: session)
    #expect(try await viewer.shows(await session.lines()))
    #expect(viewer.screen.bytes(for: .key(TerminalKey(.escape))) == Data("\u{1B}[27u".utf8))
    let leaving = "\u{1B}[<u\u{1B}[?1l\u{1B}[?2004l\u{1B}[?1049lback"
    #expect(try await viewer.shows(await session.write(Data(leaving.utf8))))
    try await Self.expectArrival(of: Self.quickKeys + Self.arrows, in: session, from: viewer.screen)
    #expect(viewer.screen.bytes(for: .paste("x", pressesReturn: false)) == Data("x".utf8))
    await viewer.leave()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(2)), arguments: [false, true])
  func aLongComposedTextArrivesInTheSessionAsWritten(isBracketed: Bool) async throws {
    let written = (0..<400).map { "line \($0): \u{4F60}\u{597D} \u{1F44D}\u{1F3FD} \"quoted\" --flag" }
    let session = try await LiveSession(writing: [Data((isBracketed ? "\u{1B}[?2004h" : "ready").utf8)])
    defer { session.removeTab() }
    let viewer = try await GateViewer(of: session)
    #expect(try await viewer.shows(await session.lines()))
    let sent = viewer.screen.bytes(for: .paste(written.joined(separator: "\n"), pressesReturn: true))
    let arrived = String(bytes: try await session.type(sent), encoding: .utf8)
    if isBracketed {
      #expect(arrived == "\u{1B}[200~" + written.joined(separator: "\n") + "\u{1B}[201~\r")
    } else {
      #expect(arrived == written.joined(separator: "\r") + "\r")
    }
    await viewer.leave()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(2)))
  func theFirstKeyArrivesWhileTheMacsWindowLeads() async throws {
    let session = try await LiveSession(writing: [Data("ready".utf8)])
    defer { session.removeTab() }
    let viewer = try await GateViewer(of: session)
    #expect(try await viewer.shows(await session.lines()))
    var expected = Data()
    for keystroke in Self.quickKeys + Self.arrows {
      let report = try await session.typeFirstInAnotherWindow(viewer.screen.bytes(for: .key(keystroke.key)))
      #expect(report.input.dropFirst(expected.count) == keystroke.sent, "\(keystroke.testDescription)")
      #expect(report.size == [session.columns - 1, session.rows], "\(keystroke.testDescription) takes the lead")
      expected = report.input
    }
    await viewer.leave()
    try await session.end()
  }

  private static func expectArrival(
    of keystrokes: [Keystroke], in session: LiveSession, from screen: TerminalScreen
  ) async throws {
    var expected = Data()
    for keystroke in keystrokes {
      let arrived = try await session.type(screen.bytes(for: .key(keystroke.key)))
      #expect(arrived.dropFirst(expected.count) == keystroke.sent, "\(keystroke.testDescription)")
      expected = arrived
    }
  }
}
