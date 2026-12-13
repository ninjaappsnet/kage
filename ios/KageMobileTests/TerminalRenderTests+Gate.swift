import Foundation
import Testing

@testable import KageMobileKit

extension TerminalRenderTests {
  struct Join: CustomTestStringConvertible, Sendable {
    var name: String
    var before: String
    var after: [String]

    var testDescription: String { name }

    private static let shell = (0..<40).map { "shell \($0)\r\n" }.joined()
    private static func cut(_ sequence: String) -> String { "\u{1B}[0mcertain\u{1B}" + sequence }
    private static let full = "\u{1B}[?1049h\u{1B}[2J\u{1B}[Hfull screen\r\n"

    static let all = [
      Join(name: "in a colour", before: "a\u{1B}[38;2;10;20", after: [";30mcolour\u{1B}[0m plain"]),
      Join(name: "after an escape", before: "line\r\nnext\u{1B}", after: ["[1;1Htop"]),
      Join(name: "in a cursor move", before: shell + "\u{1B}[5", after: [";10Hmoved"]),
      Join(name: "in a title", before: "x\u{1B}]0;a ti", after: ["tle\u{7}after the title"]),
      Join(name: "in a link", before: "\u{1B}]8;;https://example.com/a", after: ["bc\u{1B}\\link\u{1B}]8;;\u{1B}\\."]),
      Join(name: "in a device string", before: "y\u{1B}P$q", after: ["m\u{1B}\\after it"]),
      Join(name: "on the alternate screen", before: shell + full, after: ["\u{1B}[3;4Hmore"]),
      Join(name: "leaving the alternate screen", before: shell + full, after: ["\u{1B}[?1049lback in the shell\r\n$ "]),
      Join(
        name: "leaving and entering again", before: shell + full,
        after: ["\u{1B}[?1049lbetween\r\n\(full)again\u{1B}[?1049lout"]),
      Join(name: "in the sequence that leaves it", before: shell + full + "\u{1B}[?104", after: ["9lout\r\n"]),
      Join(
        name: "during a synchronized frame", before: shell + "\u{1B}[?2026h\u{1B}[2J\u{1B}[Hhalf",
        after: [" a frame\r\nwhole\u{1B}[?2026l\r\nlater"]),
      Join(
        name: "leaving the alternate screen later", before: shell + full,
        after: ["\u{1B}[0mstill full", "\u{1B}[?1049lback in the shell\r\n$ "]),
      Join(name: "before output that ends in a colour", before: shell, after: [cut("[38;2;10;20"), ";30mcolour"]),
      Join(name: "before output that ends in a title", before: shell, after: [cut("]0;a ti"), "tle\u{7}after it"]),
      Join(name: "before output that ends in an escape", before: shell, after: [cut(""), "[1;1Htop"]),
      Join(
        name: "in a scrolling region", before: shell + "\u{1B}[5;10r\u{1B}[10;1H", after: ["\r\nin\r\nside\u{1B}[r"]),
    ]
  }

  @Test(.timeLimit(.minutes(1)), arguments: Join.all)
  func aViewerThatJoinsThroughTheGateEndsWithTheSessionsScreen(_ join: Join) async throws {
    let session = try await LiveSession(writing: [Data(join.before.utf8)])
    defer { session.removeTab() }
    let viewer = try await GateViewer(of: session)
    #expect(try await viewer.shows(await session.lines()), "where it joined")
    for step in join.after {
      #expect(try await viewer.shows(await session.write(Data(step.utf8))), "after \(step.debugDescription)")
    }
    #expect(try await viewer.shows(await session.write(Data("\r\nand on".utf8))), "after more output")
    try await session.end()
    #expect(await viewer.ended())
    await viewer.leave()
  }

  @Test(.timeLimit(.minutes(1)), arguments: ["\u{754C}", "\u{1F600}", "e\u{301}"], 1...3)
  func aViewerThatJoinsInsideACharacterSeesItWhole(_ character: String, cut: Int) async throws {
    let bytes = Data(character.utf8)
    let place = min(cut, bytes.count - 1)
    let session = try await LiveSession(writing: [Data("before ".utf8) + bytes.prefix(place)])
    defer { session.removeTab() }
    let viewer = try await GateViewer(of: session)
    #expect(try await viewer.shows(await session.lines()))
    let lines = try await session.write(bytes.dropFirst(place) + Data("|".utf8))
    #expect(lines.first == "before \(character)|")
    #expect(await viewer.shows(lines))

    #expect(try await viewer.shows(await session.write(Data("\r\n\u{1B}[0mthen ".utf8) + bytes.prefix(place))))
    let later = try await session.write(bytes.dropFirst(place) + Data("|".utf8))
    #expect(later[1] == "then \(character)|")
    #expect(await viewer.shows(later), "the gate lost the start of a character")
    try await session.end()
    await viewer.leave()
  }

  @Test(.timeLimit(.minutes(2)))
  func viewersThatJoinWhileAProgramWritesEndWithItsScreen() async throws {
    let output =
      TerminalCase.all.filter { Self.notInACapture[$0.name]?.contains(.laterOutput) != true }
      .flatMap(\.pieces) + (0..<200).map { Data("\u{1B}[3\($0 % 8)mline \($0)\u{1B}[0m\r\n".utf8) }
    let cuts = output.flatMap { piece in [piece.prefix(piece.count / 2), piece.dropFirst(piece.count / 2)] }
    let session = try await LiveSession()
    defer { session.removeTab() }
    _ = try await session.report(writing: cuts, pause: 0.01)
    var viewers: [GateViewer] = []
    for _ in 0..<4 { viewers.append(try await GateViewer(of: session, untilItShows: true)) }
    let lines = try await session.lines()
    #expect(lines.contains("line 199"))
    for (index, viewer) in viewers.enumerated() {
      #expect(await viewer.shows(lines), "viewer \(index)")
      await viewer.leave()
    }
    try await session.end()
  }

  @Test(.timeLimit(.minutes(5)), arguments: TerminalCase.all)
  func aViewerOfTheGateFollowsTheOutputFromWhereverItJoins(_ fixture: TerminalCase) async throws {
    let followsLater =
      Self.notInACapture[fixture.name]?.contains(.laterOutput) != true
      || fixture.name.hasSuffix("alternate screen") || fixture.name.hasSuffix("alternate screens")
    for index in fixture.pieces.indices {
      let session = try await LiveSession(writing: Array(fixture.pieces.prefix(index + 1)))
      defer { session.removeTab() }
      let viewer = try await GateViewer(of: session)
      #expect(try await viewer.shows(await session.lines()), "joined after write \(index)")
      let rest = Array(fixture.pieces.dropFirst(index + 1))
      if followsLater, !rest.isEmpty {
        _ = try await session.report(writing: rest)
        #expect(try await viewer.shows(await session.lines()), "joined after write \(index), at the end")
      }
      try await session.end()
      await viewer.leave()
    }
  }
}

struct GateViewer {
  let screen = TerminalScreen()
  private let link: MacLink
  private let watching: Task<Void, any Error>

  init(of session: LiveSession, untilItShows: Bool = false) async throws {
    let phone = try await PairedPhone.paired()
    let link = try await MacLink.open(phone.mac.endpoint, key: phone.keys.view.signingKey)
    self.link = link
    let changes = screen.changes()
    watching = Task { [screen] in for try await frame in link.watch(session.name) { screen.apply(frame) } }
    if untilItShows { _ = await changes.first { [screen] _ in screen.picture() != .empty } }
  }

  func shows(_ lines: [String], within seconds: Double = 15) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(seconds)
    let (events, event) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let drawn = Task { [screen] in for await _ in screen.changes() { event.yield() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { event.yield() }
    defer { drawn.cancel() }
    for await _ in events {
      if screen.picture().lines.map(\.text) == lines { return true }
      if ContinuousClock.now >= deadline {
        Issue.record("shown: \(screen.picture().lines.map(\.text)) reported: \(lines)")
        return false
      }
    }
    return false
  }

  func ended() async -> Bool {
    do {
      try await watching.value
      return true
    } catch { return false }
  }

  func leave() async {
    watching.cancel()
    await link.close()
  }
}
