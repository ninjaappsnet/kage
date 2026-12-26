nonisolated extension DeviceSilenceLimits {
  /// Debug builds only: `KAGE_GATE_SILENCE_SECONDS` makes the limit shorter, so a test sees gates leave within seconds.
  static func inUse(_ environment: [String: String]) -> DeviceSilenceLimits {
    #if DEBUG
      guard let seconds = environment["KAGE_GATE_SILENCE_SECONDS"].flatMap(Int.init), seconds > 0 else {
        return .standard
      }
      return DeviceSilenceLimits(silence: .seconds(seconds))
    #else
      return .standard
    #endif
  }
}
