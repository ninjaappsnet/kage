import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
extension TypingInputTests {
  @Test(.timeLimit(.minutes(3)))
  func keysTypedWhileLargeFilesAreReadArriveWithoutWaitingForThem() async throws {
    let paired = try await PairedPhone.paired()
    let session = try await LiveSession(writing: [Data("question?".utf8)])
    defer { session.removeTab() }
    let folder = try ProjectFolder(paired.bench)
    let file = try folder.largeFile()
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    try #require(await phone.unlocksTyping())
    phone.browse(folder)
    #expect(await phone.becomes { phone.files?.pages.last?.shown != nil })
    phone.store.send(.projects(.files(.presented(.pathChanged([file])))))

    var typed = Data()
    var waits: [Duration] = []
    var filesRead = 0
    while filesRead < 3 {
      if phone.files?.pages.last?.request == nil {
        filesRead += 1
        #expect(phone.files?.pages.last?.problem == nil)
        phone.store.send(.projects(.files(.presented(.refreshed))))
      }
      let pressed = ContinuousClock.now
      #expect(phone.type("k"), "a key was dropped because of the file")
      typed.append(contentsOf: "k".utf8)
      try #require(await session.hasReceived(typed, within: 10), "typing waited for the file")
      waits.append(ContinuousClock.now - pressed)
    }
    #expect(waits.count > 20, "only \(waits.count) keys were typed while files were read")
    #expect(waits.max() ?? .zero < .seconds(1), "a key took \(waits.max() ?? .zero) of \(waits.count)")
    await phone.leave()
    #expect(try await session.end().input == typed)
  }
}
