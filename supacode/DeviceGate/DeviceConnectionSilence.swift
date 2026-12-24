import Darwin
import Foundation

/// Tells a gate that waits for its device when nothing has arrived from it for so long that it must be gone. A gate
/// that can't tell waits on.
nonisolated struct DeviceConnectionSilence {
  static var never: DeviceConnectionSilence { DeviceConnectionSilence(timer: { nil }) }

  var limits = DeviceSilenceLimits.standard
  /// Stands still while this Mac sleeps.
  var now: () -> SuspendingClock.Instant = { .now }
  var timer: () -> Int32?

  private var looked: SuspendingClock.Instant?
  private var seen: Int32?
  private var changed: SuspendingClock.Instant?
  private var changesInARow = 0
  private var hasInput = false
  private var isMisled = false

  init(timer: @escaping () -> Int32?) { self.timer = timer }

  init(environment: [String: String], process: pid_t = getpid()) {
    let ends = DeviceConnectionTimer.Ends(sshConnection: environment["SSH_CONNECTION"])
    self.init(timer: { ends.flatMap { DeviceConnectionTimer().read($0, from: process) } })
    limits = .inUse(environment)
  }

  /// `poll`, or nil when the device is gone. Input that waits comes before that, and a gate that polls without waiting,
  /// or not for its device, has work to do and is never told so.
  mutating func poll(_ polled: inout [pollfd], device: Int, upTo milliseconds: Int32) -> Int32? {
    let waits = milliseconds != 0 && polled[device].fd >= 0
    if waits, looked == nil { _ = isGone() }
    var left = milliseconds
    while true {
      let time = waits ? untilTheNextLook(atMost: left) : left
      let ready = Darwin.poll(&polled, nfds_t(polled.count), time)
      guard ready >= 0 else { return ready }
      if polled[device].revents != 0 {
        hasInput = true
        return ready
      }
      if waits, isGone() { return nil }
      if left > 0 { left -= time }
      if ready > 0 || left == 0 { return ready }
    }
  }

  private func untilTheNextLook(atMost milliseconds: Int32) -> Int32 {
    let sinceLook = looked.map { now() - $0 } ?? limits.look
    let look = Int32((max(.zero, limits.look - sinceLook) / .milliseconds(1)).rounded(.up))
    return milliseconds < 0 ? look : min(look, milliseconds)
  }

  private mutating func isGone() -> Bool {
    let now = now()
    if let looked, now - looked < limits.look { return false }
    let (before, hadInput) = (seen, hasInput)
    (looked, seen, hasInput) = (now, timer(), false)
    guard let before, let seen else {
      changesInARow = 0
      return false
    }
    guard seen == before else {
      changesInARow = min(changesInARow + 1, DeviceSilenceLimits.looksToTrust)
      changed = now
      return false
    }
    isMisled = isMisled || hadInput
    guard changesInARow == DeviceSilenceLimits.looksToTrust, !isMisled, let changed else {
      changesInARow = 0
      return false
    }
    return now - changed >= limits.silence
  }
}
