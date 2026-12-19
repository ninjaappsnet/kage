import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized)
struct TypingSizeTests {
  @Test(.timeLimit(.minutes(2)), arguments: [true, false])
  func typingFromTheAppNeverChangesTheSizeOfASession(isOpenOnTheMac: Bool) async throws {
    let size = [100, 40]
    let session = try await LiveSession(columns: 100, rows: 40, writing: [Data("question?".utf8)])
    defer { session.removeTab() }
    if !isOpenOnTheMac { _ = try await session.report(detach: true) }
    let phone = try LivePhone(try await PairedPhone.paired())
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    try #require(await phone.isReadyToType())
    #expect(try await session.report().size == size, "opening the session for typing resized it")

    #expect(phone.type("a key"))
    #expect(phone.controls.input(.key(TerminalKey(.escape))))
    #expect(phone.controls.input(.paste("a paste", pressesReturn: true)))
    let typed = Data("a key\u{1B}a paste\r".utf8)
    #expect(await session.hasReceived(typed))
    #expect(try await session.report().size == size, "typing resized the session")
    phone.choosePhotos([ChosenImage { Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) }])
    #expect(await phone.becomes { phone.typing.reason == nil })
    let withPhoto = try await session.report()
    let path = try #require(String(bytes: withPhoto.input.dropFirst(typed.count), encoding: .utf8))
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(path.hasPrefix("/tmp/kage-"))
    #expect(withPhoto.size == size, "a photo resized the session")

    phone.send(.lockTapped)
    #expect(try await phone.shows(await session.write(Data(" after locking".utf8))))
    #expect(phone.screen.picture().columns == 100)
    await phone.leave()
    let left = try await session.end()
    #expect(left.size == size)
    #expect(left.sizes == [], "the session's terminal was resized")
  }

  @Test(.timeLimit(.minutes(5)))
  func aSessionThatNeverStopsPrintingNeitherStallsNorPilesUpAndInputGetsThrough() async throws {
    let session = try await LiveSession(noisy: true)
    defer { session.removeTab() }
    let link = try await PairedPhone.paired().typingLink()
    let attachment = try await link.type(session.name)
    let appBefore = Self.memory
    let start = session.linesPrinted()
    var typed = Data()
    for round in 1...5 {
      #expect(await session.hasPrinted(start + round * 100_000, within: 60), "the session stalled")
      typed.append(UInt8(ascii: "0") + UInt8(round))
      #expect(attachment.write(typed.suffix(1)))
      #expect(await session.hasReceived(typed, within: 5), "input \(round) was held up by the output")
    }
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
