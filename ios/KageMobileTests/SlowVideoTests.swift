import AVFoundation
import Foundation
import Synchronization
import Testing

@testable import KageMobileKit

/// A video that needs more than the connection carries, so its pieces are always on the way.
@MainActor
@Suite(.serialized)
struct SlowVideoTests {
  private final class PiecesAsked: Sendable {
    private let asked = Mutex(0)

    var count: Int { asked.withLock { $0 } }

    var link: MacLinkClient {
      MacLinkClient(open: { endpoint, key in
        var link = try await MacLink.open(endpoint, key: key)
        let named = link.named
        link.named = { session, file in
          var files = named(session, file)
          if let pieces = files.pieces {
            files.pieces = { video, bytes, version in
              self.asked.withLock { $0 += 1 }
              return try await pieces(video, bytes, version)
            }
          }
          return files
        }
        return link
      })
    }
  }

  @Test(.timeLimit(.minutes(5)))
  func theChatTheProjectsAndTypingGoOnWhileAVideoLoadsAndClosingItStopsTheAsking() async throws {
    let (claude, asked) = (try await FakeClaude(), PiecesAsked())
    let clip = try KageE2E().folder.appending(path: "slow-" + UUID().uuidString + ".mp4")
    let data = try await TestVideo(seconds: 120, bitsPerSecond: 3_000_000, indexComesFirst: true).data()
    #expect(data.count > 20_000_000, "\(data.count)")
    try data.write(to: clip)
    let path = "/private" + clip.path(percentEncoded: false).replacing("/private/tmp", with: "/tmp")
    try claude.write(.assistant("Watch \(path)"))
    let paired = try await PairedPhone.paired().overASlowNetwork()
    let phone = try LivePhone(paired, link: asked.link)
    phone.open(claude.session.tab)
    try await phone.tap(path, in: claude, saying: "Watch", within: 60)
    let playback = VideoPlayback(try #require(phone.named?.video, "\(String(describing: phone.namedContent))"))
    await playback.play()
    #expect(await phone.becomes(within: 60) { asked.count > 5 }, "only \(asked.count) pieces")

    for round in 1...3 {
      let before = asked.count
      try claude.write(.assistant("Row \(round)"))
      let clock = ContinuousClock()
      let written = clock.now
      #expect(await phone.becomes(within: 15) { phone.chatTexts.last == "Row \(round)" }, "\(phone.chatTexts)")
      print("ROW \(round) after \(clock.now - written)")
      #expect(await phone.becomes(within: 30) { asked.count > before }, "the video doesn't load meanwhile")
    }
    let typing = try await paired.typingLink()
    let attachment = try await typing.type(claude.session.name)
    let loaded = asked.count
    #expect(attachment.write(Data("hello".utf8)))
    #expect(await claude.session.hasReceived(Data("hello".utf8), within: 15), "what was typed didn't arrive")
    #expect(await phone.becomes(within: 30) { asked.count > loaded }, "the video doesn't load meanwhile")
    attachment.close()
    await typing.close()

    let snapshots = phone.connection?.snapshotsAsked ?? 0
    #expect(await phone.becomes(within: 30) { phone.connection?.snapshotsAsked ?? 0 > snapshots + 1 })
    #expect(phone.connection?.generation == 1, "the connection was given up")
    #expect(phone.connection?.problem == nil)

    playback.stop()
    phone.goBack()
    let afterwards = asked.count
    #expect(await !phone.becomes(within: 5) { asked.count > afterwards }, "pieces are asked for after closing")
    await phone.leave()
    claude.session.removeTab()
    _ = try await claude.session.end()
  }
}
