import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized)
struct TypingSizeTests {
  private static let first = TerminalSize(rows: 30, columns: 50)
  private static let shown = TerminalSize(rows: 28, columns: 48)
  private static let turned = TerminalSize(rows: 20, columns: 64)

  @Test(.timeLimit(.minutes(2)))
  func aSessionOpenOnTheMacTakesTheAppsSizeAtItsFirstInputAndNotBefore() async throws {
    let session = try await LiveSession(columns: 100, rows: 40, writing: [Data("shared\r\n".utf8)])
    defer { session.removeTab() }
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))

    let link = try await paired.typingLink()
    let attachment = try await link.attach(session.name, Self.first)
    attachment.resize(Self.shown)
    #expect(try await session.report().size == [100, 40])
    #expect(attachment.write(Data("1".utf8)))
    #expect(await session.hasReceived(Data("1".utf8)))
    #expect(await session.hasSize(Self.shown))
    #expect(
      try await session.report().sizesTaken == [Self.shown.asColumnsAndRows],
      "the session took the app's size before anything was typed")
    #expect(await phone.follows(Self.shown), "the screen shown didn't follow the new size")

    attachment.resize(Self.turned)
    #expect(await session.hasSize(Self.turned))
    #expect(await phone.follows(Self.turned), "the screen shown didn't follow the turned app")

    attachment.close()
    await link.close()
    #expect(try await phone.shows(await session.write(Data("after locking".utf8))))
    let left = try await session.end()
    #expect(left.size == Self.turned.asColumnsAndRows)
    #expect(left.sizesTaken == [Self.shown, Self.turned].map(\.asColumnsAndRows), "locking changed the size")
    #expect(left.input == Data("1".utf8))
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(2)))
  func aTurnedAppGivesItsSizeToTheSessionBeingTypedInto() async throws {
    let session = try await LiveSession(columns: 100, rows: 40, writing: [Data("question?".utf8)])
    defer { session.removeTab() }
    let phone = try LivePhone(try await PairedPhone.paired())
    phone.send(.sizeChanged(Self.shown))
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    try #require(await phone.unlocksTyping())
    #expect(phone.type("1"))
    #expect(await session.hasReceived(Data("1".utf8)))
    #expect(await session.hasSize(Self.shown))
    phone.send(.sizeChanged(Self.turned))
    #expect(await session.hasSize(Self.turned))
    await phone.leave()
    #expect(try await session.end().sizesTaken == [Self.shown, Self.turned].map(\.asColumnsAndRows))
  }

  @Test(.timeLimit(.minutes(2)))
  func aSessionNobodyHasOpenTakesTheAppsSizeAtOnceAndKeepsItAfterLocking() async throws {
    let session = try await LiveSession(columns: 132, rows: 43, writing: [Data("alone\r\n".utf8)])
    defer { session.removeTab() }
    _ = try await session.report(detach: true)
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))

    let link = try await paired.typingLink()
    let attachment = try await link.attach(session.name, Self.first)
    #expect(await session.hasSize(Self.first))
    #expect(await phone.follows(Self.first))

    attachment.close()
    await link.close()
    #expect(try await phone.shows(await session.write(Data("after locking".utf8))))
    let left = try await session.end()
    #expect(left.sizesTaken == [Self.first.asColumnsAndRows], "locking changed the size")
    #expect(left.size == Self.first.asColumnsAndRows)
    #expect(left.input.isEmpty)
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(5)))
  func aSessionThatNeverStopsPrintingNeitherStallsNorPilesUpAndInputGetsThrough() async throws {
    let session = try await LiveSession(noisy: true)
    defer { session.removeTab() }
    let link = try await PairedPhone.paired().typingLink()
    let attachment = try await link.attach(session.name, Self.first)
    let appBefore = Self.memory
    let start = session.linesPrinted()
    var typed = Data()
    for round in 1...5 {
      #expect(await session.hasPrinted(start + round * 100_000, within: 60), "the session stalled")
      typed.append(UInt8(ascii: "0") + UInt8(round))
      #expect(attachment.write(typed.suffix(1)))
      #expect(await session.hasReceived(typed, within: 5), "input \(round) was held up by the output")
    }
    let onTheMac = try #require(try await session.appAttachMemory())
    #expect(onTheMac > 0)
    #expect(onTheMac < 16 * 1_024, "the Mac holds \(onTheMac) KB the app hasn't taken")
    #expect(Self.memory - appBefore < 8 << 20, "the app kept \((Self.memory - appBefore) >> 20) MB of output")
    attachment.close()
    await link.close()
    #expect(await session.hasPrinted(session.linesPrinted() + 10_000, within: 30))
    try await session.end()
  }

  private static var memory: Int {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return statistics.size_in_use
  }
}

extension LivePhone {
  fileprivate func follows(_ size: TerminalSize) async -> Bool {
    await becomes {
      let picture = self.screen.picture()
      return picture.columns == size.columns && picture.sessionRows == size.rows
    }
  }
}
