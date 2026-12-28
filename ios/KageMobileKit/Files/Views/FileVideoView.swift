import AVKit
import Combine
import SwiftUI

/// Plays a video from the Mac with the system's own player and its controls.
struct FileVideoView: View {
  let video: FileVideo
  /// False while the page goes away.
  let isOpen: Bool
  let onBroken: () -> Void
  @State private var playback: VideoPlayback
  @State private var isWaiting = false
  @Environment(\.scenePhase) private var scenePhase

  init(video: FileVideo, isOpen: Bool, onBroken: @escaping () -> Void) {
    (self.video, self.isOpen, self.onBroken) = (video, isOpen, onBroken)
    _playback = State(initialValue: VideoPlayback(video))
  }

  var body: some View {
    SystemPlayer(playback: playback)
      .background(.black)
      .accessibilityLabel(video.name.fileNameOnOneLine)
      .overlay {
        Color.clear
          .overlay {
            if isWaiting {
              ProgressView()
                .controlSize(.large)
                .accessibilityLabel("Loading video")
                .padding()
                .background(.regularMaterial, in: .circle)
                .environment(\.colorScheme, .dark)
                .transition(.opacity)
            }
          }
          .clipped()
          .allowsHitTesting(false)
      }
      .onReceive(playback.waits) { waits in
        withAnimation(waits ? .default.delay(0.3) : nil) { isWaiting = waits }
      }
      .task {
        await playback.play()
        if await playback.breaks() { onBroken() }
      }
      .onChange(of: scenePhase) { _, phase in if phase == .background { playback.player.pause() } }
      .onChange(of: isOpen) { _, isOpen in if !isOpen { playback.stop() } }
  }
}

private struct SystemPlayer: UIViewControllerRepresentable {
  let playback: VideoPlayback

  func makeCoordinator() -> VideoPlayback { playback }

  func makeUIViewController(context: Context) -> AVPlayerViewController {
    let controller = AVPlayerViewController()
    controller.player = playback.player
    controller.allowsPictureInPicturePlayback = false
    controller.updatesNowPlayingInfoCenter = false
    return controller
  }

  func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}

  static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: VideoPlayback) {
    coordinator.stop()
    controller.player = nil
    if controller.presentedViewController != nil { controller.dismiss(animated: false) }
  }
}
