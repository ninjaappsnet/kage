import AVFoundation
import Combine

/// The system's player with one video of a Mac in it.
@MainActor
final class VideoPlayback {
  let player: AVPlayer
  private let item: AVPlayerItem
  private let loader: VideoLoader
  private let delegate: VideoLoaderDelegate
  private let failures: AsyncStream<Void>
  private let watch: AnyCancellable
  private var hasSound = false

  init(_ video: FileVideo) {
    loader = video.loader
    delegate = VideoLoaderDelegate(video.loader)
    let item = AVPlayerItem(asset: delegate.asset())
    let (failures, failed) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    self.item = item
    self.failures = failures
    watch = item.publisher(for: \.status).filter { $0 == .failed }.map { _ in }
      .merge(
        with: NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
          .map { _ in }
      )
      .sink { failed.yield() }
    player = AVPlayer(playerItem: item)
    player.allowsExternalPlayback = false
  }

  nonisolated deinit {}

  /// True while the player wants to play and has nothing to show yet.
  var waits: some Publisher<Bool, Never> {
    player.publisher(for: \.timeControlStatus)
      .map { $0 == .waitingToPlayAtSpecifiedRate }
      .removeDuplicates()
      .receive(on: DispatchQueue.main)
  }

  func play() async {
    guard player.currentItem != nil else { return }
    if !hasSound {
      hasSound = true
      await VideoSound.shared.begin()
    }
    if player.currentItem != nil { player.play() }
  }

  func stop() {
    guard player.currentItem != nil else { return }
    player.pause()
    player.replaceCurrentItem(with: nil)
    if hasSound { Task { await VideoSound.shared.end() } }
  }

  /// Returns true when the player can't play the video, though its bytes could be had.
  func breaks() async -> Bool {
    if await isPlayable() { for await _ in failures { break } }
    guard !Task.isCancelled else { return false }
    return await !loader.isOver
  }

  private func isPlayable() async -> Bool { (try? await item.asset.load(.isPlayable)) ?? false }
}
