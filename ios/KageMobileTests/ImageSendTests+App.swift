import Foundation
import Testing

@testable import KageMobileKit

extension ImageSendTests {
  @Test(.timeLimit(.minutes(2))) @MainActor
  func aPhotoChosenInTheAppIsSavedAndItsPathPastedIntoItsSession() async throws {
    let session = try await LiveSession(writing: [Data("question?".utf8)])
    defer { session.removeTab() }
    let phone = try LivePhone(try await PairedPhone.paired())
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    try #require(await phone.unlocksTyping())

    let picture = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data((0..<200_000).map { UInt8($0 % 251) })
    phone.choosePhotos([ChosenImage { picture }])
    #expect(phone.typing.reason == "Sending a photo…")
    #expect(await phone.becomes { phone.typing.reason == nil })
    #expect(phone.type("\n"))
    let received = try #require(await session.received(endingIn: "\r"))
    let path = received.dropLast().description
    try #require(path.hasPrefix("/tmp/kage-") && path.hasSuffix(".png"))
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(FileManager.default.contents(atPath: path) == picture)

    phone.choosePhotos([ChosenImage { Data("no picture".utf8) }])
    #expect(
      await phone.becomes { phone.typing.reason == "Kage can only send PNG, JPEG, HEIC, GIF and WebP images." })
    await phone.leave()
    #expect(try await session.end().input == Data(received.utf8))
  }
}

extension LiveSession {
  fileprivate func received(endingIn end: String) async -> String? {
    let file = noteFile("input")
    let read: @Sendable () -> String? = { try? String(contentsOf: file, encoding: .utf8) }
    return await FileWatch.until(file, within: 20) { read()?.hasSuffix(end) == true } ? read() : nil
  }
}
