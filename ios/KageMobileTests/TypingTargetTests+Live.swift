import Foundation
import Testing

@testable import KageMobileKit

extension TypingTargetTests {
  @Test(.timeLimit(.minutes(3)))
  func onTheMacEachSessionReceivesOnlyWhatWasMadeForIt() async throws {
    let first = try await LiveSession(writing: [Data("first".utf8)])
    let second = try await LiveSession(writing: [Data("second".utf8)])
    defer {
      first.removeTab()
      second.removeTab()
    }
    let paired = try await PairedPhone.pair("Switching iPhone")
    let photo = MarkedPhoto()
    let phone = try LivePhone(paired)
    phone.open(first.tab)
    #expect(try await phone.shows(await first.lines()))
    phone.send(.lockTapped)
    #expect(!phone.type("locked"), "input was taken while typing was locked")
    try #require(await phone.isReadyToType())

    #expect(phone.type("one "))
    phone.choosePhotos([ChosenImage { photo.image }])
    #expect(phone.type("pasted just before switching"))
    phone.open(second.tab)
    #expect(!phone.type("pasted just after switching"))
    try #require(await phone.isReadyToType())
    #expect(phone.type("two"))
    #expect(await second.hasReceived(Data("two".utf8)))

    phone.open(first.tab)
    try #require(await phone.isReadyToType())
    #expect(phone.type("!"))
    #expect(await first.hasReceived(Data("one pasted just before switching!".utf8)))
    await phone.leave()
    #expect(try await paired.hasNoGateRunning(), "a gate outlives its connection")
    try photo.removeFromTheMac()
    #expect(try await first.end().input == Data("one pasted just before switching!".utf8))
    #expect(try await second.end().input == Data("two".utf8))
  }

  @Test(.timeLimit(.minutes(2)))
  func onTheMacNothingArrivesAfterTypingLocksAndItsConnectionEnds() async throws {
    let session = try await LiveSession(writing: [Data("question?".utf8)])
    defer { session.removeTab() }
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    try #require(await phone.isReadyToType())
    #expect(phone.type("1"))
    #expect(await session.hasReceived(Data("1".utf8)))
    phone.send(.lockTapped)
    #expect(!phone.type("2"))
    let key = paired.keys.typing.publicKey
    #expect(
      try await KageE2E().waitForSSHDLog(within: 20) { KageE2E.connectionEnded(of: key, in: $0) },
      "the typing connection outlives the lock")
    #expect(try await phone.shows(await session.write(Data(" still watched".utf8))))
    await phone.leave()
    #expect(try await session.end().input == Data("1".utf8))
  }
}

extension TypingTargetTests {
  /// Each of the six learns from every photo that arrives whole how long one takes just now.
  @Test(.timeLimit(.minutes(5)))
  func everyConnectionTheAppClosesInTheMiddleOfAPhotoEndsOnTheMac() async throws {
    let paired = try await PairedPhone.pair("Leaving iPhone")
    let photo = MarkedPhoto()
    let image = photo.image
    let open: @Sendable () async throws -> MacLink = {
      try await MacLink.open(paired.mac.endpoint, key: paired.keys.typing.signingKey)
    }
    let cutOff = try await withThrowingTaskGroup(of: Int.self) { group in
      for _ in 0..<6 {
        group.addTask {
          let send: @Sendable (MacLink) async throws -> Duration = { link in
            let start = ContinuousClock.now
            _ = try await link.upload(.png, image)
            return start.duration(to: .now)
          }
          let first = try await open()
          var time = try await send(first)
          await first.close()
          var cutOff = 0
          for _ in 0..<200 {
            let link = try await open()
            let upload = Task { try await send(link) }
            try await Task.sleep(for: time * Double.random(in: 0.2...0.9))
            upload.cancel()
            await link.close()
            switch await upload.result {
            case .success(let whole): time = whole
            case .failure(let error):
              #expect(error is CancellationError)
              cutOff += 1
            }
          }
          return cutOff
        }
      }
      var cutOff = 0
      for try await count in group { cutOff += count }
      return cutOff
    }
    #expect(cutOff > 600, "most photos were there before the app closed")
    #expect(try await paired.hasNoGateRunning(), "a gate outlives its connection")
    try photo.removeFromTheMac()
  }
}

/// A large photo the test finds again on the Mac, whole or cut off.
private struct MarkedPhoto: Sendable {
  private let start = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(UUID().uuidString.utf8)

  var image: Data { start + Data(count: 20 << 20) }

  func removeFromTheMac() throws {
    let folder = URL(filePath: "/tmp/kage-\(try KageE2E().user)")
    for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    where try Self.start(of: file, start.count) == start {
      try FileManager.default.removeItem(at: file)
    }
  }

  private static func start(of file: URL, _ count: Int) throws -> Data? {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    return try handle.read(upToCount: count)
  }
}

extension PairedPhone {
  /// Each gate that starts forgets the ones that ended, so this asks until only its own was there.
  fileprivate func hasNoGateRunning() async throws -> Bool {
    let gates = bench.folder.appending(path: "h/.kage/device-connections/\(deviceID.uuidString.lowercased())")
    let link = try await openLink()
    var isDone = false
    for _ in 0..<200 where !isDone {
      _ = try await link.run(.snapshot)
      isDone = try FileManager.default.contentsOfDirectory(atPath: gates.path(percentEncoded: false))
        .allSatisfy { !$0.hasPrefix("gate-") }
    }
    await link.close()
    return isDone
  }
}
