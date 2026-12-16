import Foundation
import Testing

@testable import KageMobileKit

extension TypingSizeTests {
  private static let size = TerminalSize(rows: 24, columns: 80)
  private static let attached = "stty raw -echo; printf '\\033[2J\\033[H'"
  private static let session = "supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33"

  @Test(.timeLimit(.minutes(2)), arguments: ["\u{1B}", "\u{03}", "\u{1B}[A", "\u{1B}OA", "\u{7F}", "\u{1C}"])
  func aFirstKeyThatIsNoLetterReachesASessionOpenOnTheMac(key: String) async throws {
    let session = try await LiveSession(columns: 100, rows: 40)
    defer { session.removeTab() }
    let link = try await PairedPhone.paired().typingLink()
    let attachment = try await link.attach(session.name, Self.size)
    #expect(attachment.write(Data(key.utf8)))
    #expect(await session.hasReceived(Data(key.utf8)))
    #expect(await session.hasSize(Self.size))
    await link.close()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(2)))
  func nothingIsTypedOnceTheAttachIsClosed() async throws {
    let session = try await LiveSession()
    defer { session.removeTab() }
    let link = try await PairedPhone.paired().typingLink()
    let attachment = try await link.attach(session.name, Self.size)
    #expect(attachment.write(Data("a".utf8)))
    #expect(await session.hasReceived(Data("a".utf8)))
    attachment.close()
    #expect(!attachment.write(Data("b".utf8)), "input was taken after closing")
    #expect(await attachment.end() == .ended)

    let next = try await link.attach(session.name, Self.size)
    #expect(next.write(Data("c".utf8)))
    #expect(await session.hasReceived(Data("ac".utf8)))
    await link.close()
    #expect(await next.end() == .failed)
    #expect(!next.write(Data("d".utf8)))
    #expect(try await session.end().input == Data("ac".utf8))
  }

  @Test(.timeLimit(.minutes(2)))
  func theAttachEndsWhenItsSessionDoes() async throws {
    let session = try await LiveSession(writing: [Data("bye".utf8)])
    defer { session.removeTab() }
    let link = try await PairedPhone.paired().typingLink()
    let attachment = try await link.attach(session.name, Self.size)
    #expect(attachment.write(Data("x".utf8)))
    #expect(await session.hasReceived(Data("x".utf8)))
    try await session.end()
    #expect(await attachment.end() == .ended)
    #expect(!attachment.write(Data("y".utf8)))
    #expect(try await link.run(.snapshot).exitStatus == 0, "the typing connection went with the session")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anAttachWhoseConnectionDropsHasFailed() async throws {
    let session = try await LiveSession()
    defer { session.removeTab() }
    let link = try await PairedPhone.paired().typingLink()
    let attachment = try await link.attach(session.name, Self.size)
    #expect(attachment.write(Data("x".utf8)))
    try await KageE2E().dropConnections()
    #expect(await attachment.end() == .failed)
    #expect(!attachment.write(Data("y".utf8)))
    await link.closed()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(2)))
  func anAttachNobodyHoldsIsClosed() async throws {
    let gate = try ScriptedTypingGate()
    let left = gate.marker()
    let link = try await gate.open("trap '' HUP; \(Self.attached); cat >/dev/null; : >\(left.path)")
    do { _ = try await link.attach(Self.session, Self.size) }
    #expect(await gate.exists(left), "the Mac still runs an attach the app forgot")
    await link.close()
  }

  @Test(.timeLimit(.minutes(3)))
  func inputAMacThatReadsNothingCannotTakeIsRefusedAndTheRestArrivesWholeAndInOrder() async throws {
    let gate = try ScriptedTypingGate()
    let reads = gate.marker()
    let received = gate.marker()
    let link = try await gate.open(
      "\(Self.attached); until [ -e \(reads.path) ]; do sleep 0.1; done; exec cat >\(received.path)")
    let attachment = try await link.attach(Self.session, Self.size)

    let paste = 65_536
    var taken = 0
    while taken < 400, attachment.write(Data(repeating: UInt8(33 + taken % 90), count: paste)) { taken += 1 }
    #expect(taken > 0)
    #expect(taken < 400, "\(taken * paste >> 20) MB were kept for a Mac that reads nothing")
    for _ in 0..<50 { #expect(!attachment.write(Data("!".utf8))) }

    try Data().write(to: reads)
    try #require(await gate.exists(received))
    let expected = (0..<taken).reduce(into: Data()) { $0 += Data(repeating: UInt8(33 + $1 % 90), count: paste) }
    #expect(await FileWatch.until(received, within: 60) { (try? Data(contentsOf: received)) == expected })
    let last = Data("~end~".utf8)
    #expect(attachment.write(last))
    #expect(await FileWatch.until(received, within: 20) { (try? Data(contentsOf: received)) == expected + last })
    await link.close()
  }
}
