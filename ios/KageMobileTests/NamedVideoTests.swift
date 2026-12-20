import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// The videos a message of Claude names: what is asked of the Mac for them, and what the app says.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct NamedVideoTests {
  private static func feed(size: Int64 = 10 << 20) -> VideoFeed { VideoFeed(size: size, version: "one") }

  private static func piece(_ ask: VideoFeed.Ask, size: Int64 = 10 << 20, version: String = "one") -> DeviceVideoPiece {
    DeviceVideoPiece(
      data: Data(count: ask.bytes.count), offset: ask.bytes.lowerBound, size: size, version: version)
  }

  @Test
  func nothingIsAskedBeforeThereIsAConnectionAndThenOnePieceAtATime() throws {
    var feed = Self.feed()
    #expect(feed.take(.wanted(1, 0..<(10 << 20))).isEmpty)
    let first = try #require(feed.take(.connected(1)).ask)
    #expect(first.bytes == 0..<(256 << 10))
    #expect(feed.take(.wanted(2, (5 << 20)..<(10 << 20))).isEmpty, "two pieces are asked for at once")
    let steps = feed.take(.arrived(number: first.number, Self.piece(first), took: .seconds(1)))
    #expect(steps.first == .handOver(1, Data(count: 256 << 10)))
    #expect(steps.ask?.range == 2, "what the player wants after a jump waits")
    #expect(steps.ask?.bytes.lowerBound == 5 << 20)
  }

  @Test
  func aPieceFollowsTheSpeedOfTheConnectionWithinItsBounds() throws {
    var feed = Self.feed(size: 400 << 20)
    _ = feed.take(.connected(1))
    var ask = try #require(feed.take(.wanted(1, 0..<(400 << 20))).ask)
    for (took, size) in [(Duration.milliseconds(50), 512), (.milliseconds(50), 1024), (.milliseconds(50), 1024)] {
      ask = try #require(
        feed.take(.arrived(number: ask.number, Self.piece(ask, size: 400 << 20), took: took)).ask)
      #expect(ask.bytes.count == size << 10)
    }
    for size in [512, 256, 128, 64, 64] {
      ask = try #require(
        feed.take(.arrived(number: ask.number, Self.piece(ask, size: 400 << 20), took: .seconds(4))).ask)
      #expect(ask.bytes.count == size << 10)
    }
  }

  @Test
  func aRefusalEndsThePlayingAndNothingIsAskedAfterIt() throws {
    var feed = Self.feed()
    _ = feed.take(.connected(1))
    let ask = try #require(feed.take(.wanted(1, 0..<(1 << 20))).ask)
    let refusal = RemoteFileError(code: .conflict, message: "Another conversation.")
    #expect(feed.take(.failed(number: ask.number, refusal)) == [.end(.mac(refusal)), .refuse(1)])
    #expect(feed.isOver)
    #expect(feed.take(.wanted(2, 0..<5)) == [.refuse(2)])
    #expect(feed.take(.connected(2)).isEmpty)
  }

  @Test(arguments: [("two", Int64(10 << 20), Int64(0)), ("one", 11 << 20, 0), ("one", 10 << 20, 1)])
  func aPieceOfAnotherVersionSizeOrPlaceIsNeverHandedOver(version: String, size: Int64, shift: Int64) throws {
    var feed = Self.feed()
    _ = feed.take(.connected(1))
    let ask = try #require(feed.take(.wanted(1, 0..<(1 << 20))).ask)
    var piece = Self.piece(ask, size: size, version: version)
    piece.offset += shift
    #expect(feed.take(.arrived(number: ask.number, piece, took: .zero)) == [.end(.mac(.fileChanged)), .refuse(1)])
  }

  @Test
  func aPieceLostOnALivingConnectionIsAskedForThreeTimesMore() throws {
    var feed = Self.feed()
    _ = feed.take(.connected(1))
    var ask = try #require(feed.take(.wanted(1, 0..<(1 << 20))).ask)
    for _ in 1...3 {
      #expect(feed.take(.failed(number: ask.number, KageSSHError.closed)) == [.pause])
      let again = try #require(feed.take(.pauseOver).ask)
      #expect(again.bytes == ask.bytes)
      ask = again
    }
    #expect(feed.take(.failed(number: ask.number, KageSSHError.closed)) == [.end(.noAnswer), .refuse(1)])
  }

  @Test
  func closingRefusesWhatThePlayerStillWantsAndNothingIsAskedAfterIt() throws {
    var feed = Self.feed()
    _ = feed.take(.connected(1))
    let ask = try #require(feed.take(.wanted(1, 0..<(1 << 20))).ask)
    #expect(feed.take(.closed) == [.refuse(1)])
    #expect(feed.take(.arrived(number: ask.number, Self.piece(ask), took: .zero)).isEmpty)
    #expect(feed.take(.connected(2)).isEmpty)
    #expect(feed.take(.wanted(2, 0..<5)) == [.refuse(2)])
  }

  @Test(arguments: ["clip.mp4", "clip.MOV", "clip.m4v"])
  func aVideoOpensOnceItsFirstByteToldItsVersion(name: String) async throws {
    let phone = await NamedPhone("/tmp/" + name)
    await phone.isVideo(0, size: DeviceVideo.largestFile)
    #expect(phone.asks == [.stat("/tmp/" + name), .piece("/tmp/" + name, 0..<1, version: nil)])
    await phone.firstByte(1, size: DeviceVideo.largestFile)
    let video = try #require(phone.named?.video, "\(String(describing: phone.content))")
    #expect(video.size == DeviceVideo.largestFile)
    #expect(phone.content?.notice == nil)
  }

  struct Refused: Sendable {
    var name: String
    var size: Int64 = 5
    var reason: FileContent.Reason
    var words: String

    static let all = [
      Refused(
        name: "clip.mp4", size: DeviceVideo.largestFile + 1, reason: .videoTooLarge,
        words: "Videos over 500 MB can't be played."),
      Refused(name: "clip.mkv", reason: .otherVideo, words: "Only MP4, MOV and M4V videos can be played."),
      Refused(name: "clip.WebM", reason: .otherVideo, words: "Only MP4, MOV and M4V videos can be played."),
      Refused(
        name: "clip.mov", size: 0, reason: .brokenVideo, words: "This video is damaged or of a kind iOS can't play."),
    ]
  }

  @Test(arguments: Refused.all)
  func whatCantBePlayedSaysWhyWithoutAskingForAPiece(refused: Refused) async {
    let phone = await NamedPhone("/tmp/" + refused.name)
    await phone.isVideo(0, size: refused.size)
    #expect(phone.content?.shown == .file(.notShown(size: refused.size, refused.reason)))
    #expect(refused.reason.message == refused.words)
    #expect(phone.asks.count == 1)
  }

  @Test
  func anOlderKageSaysThatItNeedsAnUpdate() async {
    let tooLarge = RemoteFileError(code: .tooLarge, message: "Too large.", size: 30 << 20)
    for error in [tooLarge, MacFilesProblem.olderKage] as [any Error] {
      let phone = await NamedPhone("/tmp/clip.mp4")
      await phone.isVideo(0, size: 30 << 20)
      await phone.fail(1, error)
      #expect(phone.words == "Update Kage on this Mac to see this.")
    }
  }

  @Test
  func aVideoOfAProjectIsNeverReadInPieces() async throws {
    let files = ScriptedFiles()
    let content = Task { try await FileContent.load("/app/clip.mp4", from: files.client) }
    await Settled.after { files.asks.count }
    files.answer(0, .success(.info(RemoteFileStatResult(kind: .file, size: 30 << 20, mtime: 0))))
    #expect(try await content.value == .notShown(size: 30 << 20, .tooLarge))
    #expect(files.asks == [.stat("/app/clip.mp4")])
  }

  @Test
  func whyAVideoEndedStandsInItsPlaceWithTryAgain() async throws {
    let ends: [(VideoEnd, String)] = [
      (.mac(.fileChanged), "The video changed on the Mac."),
      (
        .mac(RemoteFileError(code: .conflict, message: "Another conversation.")),
        "This conversation is over. The tab has another one now."
      ),
      (
        .gate(.refused(exitStatus: 1, reason: DeviceGateRefusal.unknownTarget.message)),
        "Claude has ended in this tab, so what it named can't be opened."
      ),
      (.mac(RemoteFileError(code: .permission, message: "No.")), "The Mac doesn't show this to this device."),
      (.noAnswer, try #require(KageSSHError.noAnswer.errorDescription)),
    ]
    for (end, words) in ends {
      let phone = try await Self.phoneWithVideo()
      let video = try #require(phone.named?.video)
      await phone.send(.videoStopped(VideoStop(video: video, reason: .ended(end))))
      #expect(phone.content?.shown == nil)
      #expect(phone.content?.notice == .init(text: words, offersTryAgain: true))
      await phone.send(.refreshed)
      #expect(phone.asks.last == .stat("/tmp/clip.mp4"), "Try Again asks for nothing")
    }
  }

  @Test
  func aLateEndOfAnEarlierVideoChangesNothing() async throws {
    let phone = try await Self.phoneWithVideo()
    let early = try #require(phone.named?.video)
    await phone.send(.refreshed)
    await phone.isVideo(2, size: 5)
    await phone.firstByte(3, size: 5)
    let video = try #require(phone.named?.video)
    #expect(video != early)
    await phone.send(.videoStopped(VideoStop(video: early, reason: .ended(.mac(.fileChanged)))))
    await phone.send(.videoStopped(VideoStop(video: early, reason: .unplayable)))
    #expect(phone.named?.video == video)
  }

  @Test
  func aVideoThePlayerCantPlaySaysSo() async throws {
    let phone = try await Self.phoneWithVideo()
    let video = try #require(phone.named?.video)
    await phone.send(.videoStopped(VideoStop(video: video, reason: .unplayable)))
    #expect(phone.content?.shown == .file(.notShown(size: 10, .brokenVideo)))
  }

  @Test
  func aVideoStaysOpenWhileItsConnectionIsMadeAgainAndIsNotLoadedAgain() async throws {
    let phone = try await Self.phoneWithVideo()
    let video = try #require(phone.named?.video)
    let asked = phone.asks.count
    await phone.reconnect()
    #expect(phone.named?.open?.generation == 2)
    #expect(phone.named?.video == video, "the video was loaded again")
    #expect(phone.content?.notice == nil)
    #expect(phone.asks.count == asked)
  }

  @Test
  func closingOrLeavingAVideoEndsItsLoader() async throws {
    for leave in [ProjectsFeature.Action.named(.dismiss), .tabOpened(nil)] {
      let phone = try await Self.phoneWithVideo()
      let video = try #require(phone.named?.video)
      #expect(await !video.loader.isOver)
      await phone.send(leave)
      await Self.settle(video.loader)
      #expect(await video.loader.isOver, "\(leave)")
    }
  }

  private static func phoneWithVideo() async throws -> NamedPhone {
    let phone = await NamedPhone("/tmp/clip.mp4")
    await phone.isVideo(0, size: 10)
    await phone.firstByte(1, size: 10)
    try #require(phone.named?.video != nil, "\(String(describing: phone.content))")
    return phone
  }

  /// What was put on the loader's queue before this has been done.
  private static func settle(_ loader: VideoLoader) async {
    await withCheckedContinuation { done in loader.queue.async { done.resume() } }
  }
}

extension [VideoFeed.Step] {
  var ask: VideoFeed.Ask? {
    compactMap { if case .ask(let ask) = $0 { ask } else { nil } }.first
  }
}

extension NamedPhone {
  func isVideo(_ number: Int, size: Int64) async {
    await answer(number, .info(.init(kind: .file, size: size, mtime: 0)))
  }

  func firstByte(_ number: Int, size: Int64) async {
    await answer(number, .piece(DeviceVideoPiece(data: Data([0]), offset: 0, size: size, version: "one")))
  }
}
