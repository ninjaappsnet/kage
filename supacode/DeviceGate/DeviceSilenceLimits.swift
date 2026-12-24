/// How long nothing may arrive from a device before a gate that waits for it takes it as gone, and how often it looks.
nonisolated struct DeviceSilenceLimits: Equatable, Sendable {
  static let standard = DeviceSilenceLimits(silence: .seconds(180))
  static let looksInSilence = 12
  /// Changes of the timer in as many looks in a row before a gate believes it.
  static let looksToTrust = 3

  var silence: Duration
  var look: Duration { silence / Self.looksInSilence }
}
