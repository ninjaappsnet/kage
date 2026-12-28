import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension TypingCutOffTests {
  enum Leaving: CaseIterable {
    case anotherSession
    case theList
    case typingLocked
    case sessionEnded

    var reason: String {
      switch self {
      case .anotherSession, .theList: "its session was left first"
      case .typingLocked: "typing was locked first"
      case .sessionEnded: "typing into its session ended first"
      }
    }
  }

  @Test(.timeLimit(.minutes(1)), arguments: Leaving.allCases, Way.allCases)
  func aPhotoWhoseSessionWasLeftNeverReachesTheMac(_ leaving: Leaving, _ way: Way) async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let album = Album()
    if way == .whileItsChannelOpens { phone.onTheirWay.hold() }
    phone.pick(album.photos(2))
    #expect(phone.typingState.attach?.photosOnTheirWay == 2, "they weren't taken")
    if way == .whileItsChannelOpens {
      await phone.settle()
      #expect(phone.onTheirWay.held == [album.sent(1)])
    }
    let read = album.read
    phone.leave(leaving)
    #expect(phone.typingState.photoProblem == "2 photos weren't pasted: \(leaving.reason).")
    await phone.settle()
    phone.onTheirWay.letGo()
    await phone.settle()
    #expect(phone.onTheirWay.heard.isEmpty, "the Mac got a photo of a session that was left")
    #expect(album.read == read, "a photo was read from the library after its session was left")
  }

  @Test(.timeLimit(.minutes(1)))
  func bothBatchesOfASessionThatWasLeftStayOnThePhone() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let album = Album()
    phone.onTheirWay.hold()
    phone.pick(album.photos(1))
    phone.pick(album.photos(1))
    await phone.settle()
    #expect(phone.onTheirWay.held.count == 2)
    phone.leave(.anotherSession)
    await phone.settle()
    phone.onTheirWay.letGo()
    await phone.settle()
    #expect(phone.onTheirWay.heard.isEmpty)
  }

  @Test(.timeLimit(.minutes(1)))
  func onlyThePhotosChosenAfterTheSessionWasOpenedAgainReachTheMac() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let album = Album()
    phone.onTheirWay.hold()
    phone.pick(album.photos(1))
    await phone.settle()
    phone.leave(.theList)
    await phone.settle()
    await phone.show(.first)
    await phone.after { phone.typing.openAttach() }
    phone.pick(album.photos(1))
    #expect(phone.typingState.attach?.photosOnTheirWay == 1, "the session wasn't ready again")
    await phone.settle()
    phone.onTheirWay.letGo()
    await phone.settle()
    #expect(phone.onTheirWay.heard == [album.sent(2)])
  }

  @Test(.timeLimit(.minutes(1)))
  func photosWhoseSessionStaysReachTheMacExactlyOnce() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let album = Album()
    phone.onTheirWay.hold()
    phone.pick(album.photos(2))
    await phone.settle()
    phone.onTheirWay.letGo()
    for path in ["/tmp/one.png", "/tmp/two.png"] { await phone.after { phone.typing.answerUpload(.success(path)) } }
    #expect(phone.onTheirWay.heard == [album.sent(1), album.sent(2)])
    #expect(phone.typingState.photoProblem == nil)
  }
}

/// Made-up photos, each with bytes of its own, which counts how often one is read.
@MainActor
private final class Album {
  private let reads = LockIsolated(0)
  private var made = 0

  nonisolated deinit {}

  var read: Int { reads.value }

  func photos(_ count: Int) -> [ChosenImage] {
    (0..<count).map { _ in
      made += 1
      return ChosenImage { [reads, bytes = Self.bytes(made)] in
        reads.withValue { $0 += 1 }
        return bytes
      }
    }
  }

  func sent(_ number: Int) -> RequestsOnTheirWay.Sent { .photo(Self.bytes(number)) }

  private static func bytes(_ number: Int) -> Data {
    Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, UInt8(number)])
  }
}

extension TypingPhone {
  fileprivate func pick(_ photos: [ChosenImage]) {
    store.send(.projects(.typing(.photosChosen(photos, for: target(.first)))))
  }

  fileprivate func leave(_ leaving: TypingCutOffTests.Leaving) {
    switch leaving {
    case .anotherSession: store.send(.projects(.tabOpened(tab(.second))))
    case .theList: store.send(.projects(.tabOpened(nil)))
    case .typingLocked: store.send(.projects(.typing(.lockTapped)))
    case .sessionEnded:
      let number = typingState.attach?.number ?? 0
      store.send(.projects(.typing(.attachOver(.init(number: number, reason: .ended(.ended))))))
    }
  }
}
