import AVFoundation
import AVKit
import SwiftUI
import Testing

@testable import KageMobileKit

/// The system's own player with videos made on the spot, fed from memory as the Mac feeds it.
extension NamedVideoTests {
  struct Kind: Sendable, CustomTestStringConvertible {
    var name: String
    var codec = AVVideoCodecType.h264
    var type = AVFileType.mp4
    var indexComesFirst = false

    var testDescription: String { "\(name), \(codec.rawValue), index \(indexComesFirst ? "first" : "last")" }

    static let all = [
      Kind(name: "clip.mp4"), Kind(name: "clip.mp4", indexComesFirst: true),
      Kind(name: "clip.mov", codec: .hevc, type: .mov), Kind(name: "clip.m4v", type: .m4v, indexComesFirst: true),
    ]
  }

  private struct Playing {
    let served: ServedVideo
    let video: FileVideo
    let playback: VideoPlayback
    let window: ShownWindow

    @MainActor
    init(_ served: ServedVideo, name: String = "clip.mp4") async throws {
      self.served = served
      video = await served.video(name)
      playback = VideoPlayback(video)
      window = try ShownWindow(Color.black)
      playback.player.currentItem?.preferredForwardBufferDuration = 2
    }

    @MainActor var seconds: Double { playback.player.currentTime().seconds }

    @MainActor func reaches(_ second: Double) async -> Bool {
      await window.becomes(within: 20) { seconds >= second }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: Kind.all)
  func aVideoStartsBeforeItIsWhole(kind: Kind) async throws {
    let data = try await TestVideo(
      codec: kind.codec, type: kind.type, seconds: 40, indexComesFirst: kind.indexComesFirst
    ).data()
    let playing = try await Playing(ServedVideo(data, holdsAfter: data.count / 2), name: kind.name)
    await playing.playback.play()
    #expect(await playing.reaches(1), "it stands at \(playing.seconds) s with \(playing.served.given) bytes")
    #expect(playing.served.given < data.count * 3 / 4, "\(playing.served.given) of \(data.count) bytes were needed")
    playing.served.free()
    playing.playback.stop()
    playing.video.loader.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func aVideoCanBePausedAndMovedThroughAndPlaysToItsEnd() async throws {
    let playing = try await Playing(ServedVideo(try await TestVideo(seconds: 30).data()))
    let player = playing.playback.player
    await playing.playback.play()
    #expect(await playing.reaches(0.5))
    player.pause()
    let paused = playing.seconds
    _ = await playing.window.becomes(within: 1) { false }
    #expect(abs(playing.seconds - paused) < 0.05, "it went on from \(paused) to \(playing.seconds)")
    for place in [25.0, 3] {
      let isThere = await player.seek(to: CMTime(seconds: place, preferredTimescale: 600))
      #expect(isThere)
      await playing.playback.play()
      #expect(await playing.reaches(place + 0.5), "it stands at \(playing.seconds) s, wanted \(place)")
      #expect(playing.seconds < place + 5)
    }
    await player.seek(to: CMTime(seconds: 28.5, preferredTimescale: 600))
    #expect(await playing.reaches(29.9), "it stands at \(playing.seconds) s")
    playing.playback.stop()
    playing.video.loader.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func theAppHoldsOnePieceAtATimeAndLeavesNoFile() async throws {
    let data = try await TestVideo(seconds: 60, bitsPerSecond: 4_000_000).data()
    #expect(data.count > 20 << 20, "\(data.count)")
    let before = try Self.filesOfTheApp()
    let playing = try await Playing(ServedVideo(data))
    playing.playback.player.currentItem?.preferredForwardBufferDuration = 60
    await playing.playback.play()
    #expect(await playing.reaches(2))
    _ = await playing.window.becomes(within: 20) { playing.served.given > 10 << 20 }
    #expect(playing.served.given > 10 << 20)
    #expect(playing.served.mostUnderway == 1)
    #expect(playing.served.asks.allSatisfy { $0.count <= DeviceVideoPiece.largest })
    let written = try Self.filesOfTheApp().filter { before[$0.key] != $0.value }
    #expect(written.values.reduce(0, +) < 256 << 10, "\(written)")
    playing.playback.stop()
    playing.video.loader.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func afterClosingNothingMoreIsAskedFor() async throws {
    let data = try await TestVideo(seconds: 40).data()
    let playing = try await Playing(ServedVideo(data, holdsAfter: data.count / 3))
    await playing.playback.play()
    #expect(await playing.window.becomes { playing.served.isHolding })
    playing.video.loader.close()
    let asked = playing.served.asks.count
    playing.served.free()
    _ = await playing.window.becomes(within: 2) { playing.served.asks.count > asked }
    #expect(playing.served.asks.count == asked)
    playing.playback.stop()
  }

  @Test(.timeLimit(.minutes(1)))
  func brokenBytesAreToldApartFromARefusal() async throws {
    let broken = try await Playing(ServedVideo(Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })))
    await broken.playback.play()
    #expect(await broken.playback.breaks())

    let refused = try await Playing(ServedVideo(try await TestVideo(seconds: 5).data()))
    await refused.video.loader.connected(
      VideoLoader.Link(generation: 2, pieces: { _, _, _ in throw RemoteFileError.fileChanged }))
    await refused.playback.play()
    #expect(await !refused.playback.breaks(), "a refusal is told as a broken video")
    var ends = refused.video.loader.ends.makeAsyncIterator()
    #expect(await ends.next() == .mac(.fileChanged))
  }

  @Test(.timeLimit(.minutes(2)))
  func tappingAVideoInTheChatPlaysItWithTheSystemsControlsAndDoneStopsIt() async throws {
    let served = ServedVideo(try await TestVideo(seconds: 20).data())
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    app.mac.namedFiles.serve(served)
    try #require(await app.connects(answering: .withClaude()))
    app.open(MacSnapshot.firstTab)
    try #require(await app.window.becomes { !app.mac.chats.isEmpty })
    app.mac.sendChat(.opened(ChatPages(rows: [.assistant(text: "A clip")]).page(1...1)))
    app.send(.projects(.namedFileTapped(.scripted("/tmp/clip.mp4", on: app.paired.id))))

    var controller: AVPlayerViewController? { Self.player(in: app.window.window.rootViewController) }
    try #require(await app.window.becomes { controller?.player != nil }, "\(reader.labels)")
    let shown = try #require(controller)
    let player = try #require(shown.player)
    #expect(shown.showsPlaybackControls)
    #expect(!shown.allowsPictureInPicturePlayback)
    #expect(!player.allowsExternalPlayback)
    #expect(AVAudioSession.sharedInstance().category == .playback, "silent on a device that is silenced")
    #expect(await app.window.becomes { player.currentTime().seconds > 0.5 })

    app.enter(.background)
    #expect(await app.window.becomes { player.rate == 0 }, "it plays on behind another app")
    app.enter(.active)
    player.play()
    #expect(await app.window.becomes { player.rate > 0 })
    app.send(.projects(.named(.dismiss)))
    #expect(await app.window.becomes { player.currentItem == nil }, "it plays on after closing")
  }

  @Test(.timeLimit(.minutes(2)))
  func aVideoStillLoadingSaysSoAndItsNameCanBeReadOnTheBlack() async throws {
    let served = ServedVideo(try await TestVideo(seconds: 20).data(), holdsAfter: 0)
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    app.mac.namedFiles.serve(served)
    try #require(await app.connects(answering: .withClaude()))
    app.open(MacSnapshot.firstTab)
    try #require(await app.window.becomes { !app.mac.chats.isEmpty })
    app.mac.sendChat(.opened(ChatPages(rows: [.assistant(text: "A clip")]).page(1...1)))
    app.send(.projects(.namedFileTapped(.scripted("/tmp/clip.mp4", on: app.paired.id))))

    #expect(await app.window.becomes { reader.labels.contains("Loading video") }, "\(reader.labels)")
    let root = app.window.window.rootViewController
    let player = try #require(Self.player(in: root)?.player)
    let bar = try #require(Self.bar(named: "clip.mp4", in: root))
    #expect(bar.traitCollection.userInterfaceStyle == .dark, "the name is black on black")

    served.free()
    #expect(await app.window.becomes(within: 20) { player.currentTime().seconds > 0.5 })
    #expect(await app.window.becomes { !reader.labels.contains("Loading video") }, "it says so though it plays")
    app.send(.projects(.named(.dismiss)))
  }

  private static func bar(named name: String, in controller: UIViewController?) -> UINavigationBar? {
    guard let controller else { return nil }
    if let bar = (controller as? UINavigationController)?.navigationBar, bar.topItem?.title == name { return bar }
    return (controller.children + [controller.presentedViewController].compactMap(\.self)).lazy
      .compactMap { Self.bar(named: name, in: $0) }.first
  }

  private static func player(in controller: UIViewController?) -> AVPlayerViewController? {
    guard let controller else { return nil }
    if let player = controller as? AVPlayerViewController { return player }
    return (controller.children + [controller.presentedViewController].compactMap(\.self)).lazy
      .compactMap(player).first
  }

  private static func filesOfTheApp() throws -> [String: Int] {
    let home = URL(filePath: NSHomeDirectory())
    let files = FileManager.default.enumerator(at: home, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
    return (files?.compactMap { $0 as? URL } ?? []).reduce(into: [:]) { sizes, file in
      let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
      if values?.isRegularFile == true { sizes[file.path] = values?.fileSize }
    }
  }
}
