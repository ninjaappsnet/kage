import AVFoundation

/// Sound for the videos on screen, switched away from the main thread because the system can take its time. Other apps
/// get theirs back when the last video is gone.
actor VideoSound {
  static let shared = VideoSound()

  private var videos = 0

  /// With sound also when the device is silenced, as videos play elsewhere.
  func begin() {
    videos += 1
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
  }

  func end() {
    videos -= 1
    guard videos == 0 else { return }
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}
