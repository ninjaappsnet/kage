import ConcurrencyExtras
import Darwin
import Foundation

@testable import supacode

/// Notes by its own clock, on a thread of its own, when each client's beats were answered and when its gate was gone. A
/// Mac under load can keep a client from beating for longer than a short limit, and then its gate is right to leave.
nonisolated final class BeatWatch: Sendable {
  private struct Seen: Sendable {
    var timer: Int32?
    var beats: [Double] = []
    var left: Double?
  }

  private let start = ContinuousClock.now
  private let gates: [BeatingPhone.Gate]
  private let seen = LockIsolated<[WaitingGate: Seen]>([:])
  private let end = LockIsolated<Double?>(nil)

  init(_ gates: [BeatingPhone.Gate]) {
    self.gates = gates
    Thread.detachNewThread { [self] in
      while end.value == nil {
        for gate in gates { look(at: gate) }
        poll(nil, 0, 200)
      }
    }
  }

  func stop() { end.withValue { $0 = $0 ?? now } }

  /// The longest time without an answered beat, up to when the gate was gone or the watch ended.
  func longestSilence(of kind: WaitingGate) -> Double {
    let seen = seen.value[kind] ?? Seen()
    let times = [0] + seen.beats + [seen.left ?? end.value ?? now]
    return zip(times, times.dropFirst()).map { $1 - $0 }.max() ?? 0
  }

  func times(of kind: WaitingGate) -> String {
    let seen = seen.value[kind] ?? Seen()
    let beats = seen.beats.suffix(12).map { String(format: "%.1f", $0) }.joined(separator: " ")
    return "gone at \(seen.left.map { String(format: "%.1f", $0) } ?? "never"), last beats at \(beats)"
  }

  private var now: Double { (ContinuousClock.now - start) / .seconds(1) }

  private func look(at gate: BeatingPhone.Gate) {
    let timer = DeviceConnectionTimer.Socket.open(by: gate.client.processID)?.first?.timer
    let isGone = !gate.process.isRunning
    let now = now
    seen.withValue { seen in
      var one = seen[gate.kind] ?? Seen()
      if let timer, timer != one.timer { one.beats.append(now) }
      one.timer = timer ?? one.timer
      if isGone, one.left == nil { one.left = now }
      seen[gate.kind] = one
    }
  }
}
