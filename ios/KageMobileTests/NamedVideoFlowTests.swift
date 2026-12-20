import AVFoundation
import Foundation
import SwiftUI
import Testing

@testable import KageMobileKit

/// The whole way over SSH: a made-up conversation names a video, and the real gate gives the player its pieces.
@MainActor
@Suite(.serialized)
struct NamedVideoFlowTests {
  private struct Clips {
    let url: URL

    init() throws {
      url = try KageE2E().folder.appending(path: "clips-" + UUID().uuidString)
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func path(_ name: String) -> String {
      "/private" + url.path(percentEncoded: false).replacing("/private/tmp", with: "/tmp") + "/" + name
    }

    func file(_ name: String, _ data: Data) throws { try data.write(to: url.appending(path: name)) }

    func hollow(_ name: String, size: Int64) throws {
      try file(name, Data())
      let handle = try FileHandle(forWritingTo: url.appending(path: name))
      defer { try? handle.close() }
      try handle.truncate(atOffset: UInt64(size))
    }
  }

  private struct Scene {
    let claude: FakeClaude
    let clips: Clips
    let phone: LivePhone
    let playback: VideoPlayback

    @MainActor var player: AVPlayer { playback.player }

    @MainActor
    func reaches(_ second: Double) async -> Bool {
      let window = try? ShownWindow(Color.black)
      return await window?.becomes(within: 30) { player.currentTime().seconds >= second } ?? false
    }
  }

  /// A video of 40 s that plays, of which the player has only the first seconds.
  private func playing() async throws -> Scene {
    let (claude, clips) = (try await FakeClaude(), try Clips())
    try clips.file("clip.mp4", try await TestVideo(seconds: 40, bitsPerSecond: 4_000_000).data())
    try claude.write(.assistant("Watch \(clips.path("clip.mp4"))"))
    let phone = try LivePhone(try await .paired())
    phone.open(claude.session.tab)
    try await phone.tap(clips.path("clip.mp4"), in: claude, saying: "Watch")
    let video = try #require(phone.named?.video, "\(String(describing: phone.namedContent))")
    let playback = VideoPlayback(video)
    playback.player.currentItem?.preferredForwardBufferDuration = 2
    await playback.play()
    let scene = Scene(claude: claude, clips: clips, phone: phone, playback: playback)
    try #require(await scene.reaches(0.5), "it doesn't play")
    playback.player.pause()
    return scene
  }

  private func finish(_ scene: Scene) async throws {
    scene.playback.stop()
    scene.phone.goBack()
    try await finish(scene.phone, scene.claude)
  }

  private func finish(_ phone: LivePhone, _ claude: FakeClaude) async throws {
    await phone.leave()
    claude.session.removeTab()
    let report = try await claude.session.end()
    #expect(report.input.isEmpty, "the session got input")
  }

  /// Moves to a place the player has nothing of yet, so that it has to ask.
  private func jump(_ scene: Scene) {
    scene.player.seek(to: CMTime(seconds: 35, preferredTimescale: 600))
    scene.player.play()
  }

  @Test(.timeLimit(.minutes(2)))
  func aVideoPlaysFromTheMacGoesOnOverTheNextConnectionAndIsLoggedOnceAChannel() async throws {
    let scene = try await playing()
    let video = scene.phone.named?.video
    try await KageE2E().dropConnections()
    #expect(await scene.phone.becomes(within: 40) { scene.phone.connection?.generation == 2 })
    jump(scene)
    #expect(await scene.reaches(36), "it stands at \(scene.player.currentTime().seconds)")
    #expect(scene.phone.named?.video == video, "the video was loaded again")
    #expect(scene.phone.namedContent?.notice == nil)
    let reads = try await PairedPhone.paired().gateActions(on: scene.clips.path("clip.mp4"))
    #expect(reads.count { $0 == "named read" } <= 3, "\(reads)")
    try await finish(scene)
  }

  @Test(.timeLimit(.minutes(2)))
  func aVideoReplacedOnTheMacEndsWithTheReasonAndTryAgainPlaysTheNewOne() async throws {
    let scene = try await playing()
    try scene.clips.file("new.mp4", try await TestVideo(seconds: 5).data())
    let clip = scene.clips.url.appending(path: "clip.mp4")
    #expect(rename(scene.clips.url.appending(path: "new.mp4").path, clip.path) == 0)
    jump(scene)
    #expect(await scene.phone.becomes { scene.phone.named?.video == nil })
    #expect(scene.phone.namedContent?.notice == .init(text: "The video changed on the Mac.", offersTryAgain: true))
    try await scene.phone.send(named: .refreshed)
    #expect(scene.phone.named?.video?.size == Int64(try Data(contentsOf: clip).count))
    try await finish(scene)
  }

  @Test(.timeLimit(.minutes(2)))
  func anotherConversationEndsThePlayingWithTheReason() async throws {
    let scene = try await playing()
    try scene.claude.startConversation()
    try scene.claude.write(.user("The second one"))
    jump(scene)
    #expect(await scene.phone.becomes { scene.phone.named?.video == nil })
    #expect(scene.phone.namedContent?.notice?.text == "This conversation is over. The tab has another one now.")
    try await finish(scene)
  }

  @Test(.timeLimit(.minutes(2)))
  func theEndOfClaudeEndsThePlayingWithTheReason() async throws {
    let scene = try await playing()
    try await scene.claude.end()
    jump(scene)
    #expect(await scene.phone.becomes { scene.phone.named?.video == nil })
    #expect(
      scene.phone.namedContent?.notice?.text == "Claude has ended in this tab, so what it named can't be opened.")
    try await finish(scene)
  }

  @Test(.timeLimit(.minutes(2)))
  func whatCantBePlayedSaysSo() async throws {
    let (claude, clips) = (try await FakeClaude(), try Clips())
    try clips.hollow("long.mp4", size: DeviceVideo.largestFile + 1)
    try clips.file("other.mkv", Data([1, 2, 3]))
    try clips.file("hidden.mkv", Data([1, 2, 3]))
    try FileManager.default.createSymbolicLink(
      atPath: clips.path("link.mp4"), withDestinationPath: clips.path("hidden.mkv"))
    let names = ["long.mp4", "other.mkv", "link.mp4"].map(clips.path)
    try claude.write(.assistant("See " + names.joined(separator: " and ")))
    let phone = try LivePhone(try await .paired())
    phone.open(claude.session.tab)
    let expected: [FileContent] = [
      .notShown(size: DeviceVideo.largestFile + 1, .videoTooLarge), .notShown(size: 3, .otherVideo),
      .notShown(size: 3, .otherVideo),
    ]
    for (name, content) in zip(names, expected) {
      try await phone.tap(name, in: claude, saying: "See")
      #expect(phone.namedContent?.shown == .file(content), "\(name): \(String(describing: phone.namedContent))")
      phone.goBack()
    }
    try await finish(phone, claude)
  }
}
