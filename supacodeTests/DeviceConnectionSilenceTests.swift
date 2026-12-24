import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// A gate's wait with a clock and a timer handed in. Input goes through a real pipe.
nonisolated private final class SilenceBench {
  private let time = LockIsolated(SuspendingClock.now)
  private let timer = LockIsolated<Int32?>(0)
  private let looks = LockIsolated(0)
  private let pipe = Pipe()
  private var silence: DeviceConnectionSilence

  init(reading read: ((Int32?) -> Int32?)? = nil) {
    let read = read ?? { $0 }
    silence = DeviceConnectionSilence(timer: { nil })
    silence.now = { [time] in time.value }
    silence.timer = { [timer, looks] in
      looks.withValue { $0 += 1 }
      return read(timer.value)
    }
    _ = wait()
  }

  var timesLooked: Int { looks.value }

  func becomes(_ value: Int32?) { timer.setValue(value) }
  func moves() { timer.withValue { $0 = ($0 ?? 0) + 10_000 } }
  func sends() throws { try pipe.fileHandleForWriting.write(contentsOf: Data("x".utf8)) }
  func sleepsOrWaits(_ duration: Duration) { time.withValue { $0 = $0.advanced(by: duration) } }

  /// One wait of a gate. Nil when the gate is to leave, else whether there was input, which it then reads.
  func wait(upTo milliseconds: Int32 = 1, descriptor: Int32? = nil) -> Bool? {
    let input = pipe.fileHandleForReading.fileDescriptor
    var polled = [pollfd(fd: descriptor ?? input, events: Int16(POLLIN), revents: 0)]
    guard silence.poll(&polled, device: 0, upTo: milliseconds) != nil else { return nil }
    guard polled[0].revents != 0 else { return false }
    _ = DeviceSessionWatch.read(input)
    return true
  }

  /// The next look of a gate; false when it leaves.
  func stays(moving: Bool = false, sending: Bool = false) throws -> Bool {
    if moving { moves() }
    if sending { try sends() }
    sleepsOrWaits(DeviceSilenceLimits.standard.look)
    guard let hasRead = wait() else { return false }
    return hasRead ? wait() != nil : true
  }

  func isArmed() throws -> Bool {
    try (0..<DeviceSilenceLimits.looksToTrust).allSatisfy { _ in try stays(moving: true) }
  }

  func staysThrough(_ looks: Int) throws -> Bool { try (0..<looks).allSatisfy { _ in try stays() } }
}

struct DeviceConnectionSilenceTests {
  private static let looks = DeviceSilenceLimits.looksInSilence
  private static let long = 5 * DeviceSilenceLimits.looksInSilence

  @Test func theLimitIsThreeMinutesAndALookFifteenSeconds() {
    #expect(DeviceSilenceLimits.standard.silence == .seconds(180))
    #expect(DeviceSilenceLimits.standard.look == .seconds(15))
    #expect(DeviceSilenceLimits.inUse([:]) == .standard)
    #expect(DeviceConnectionSilence(timer: { nil }).limits == .standard)
  }

  @Test func aShortLimitIsOnlyInDebugBuilds() throws {
    #expect(DeviceSilenceLimits.inUse(["KAGE_GATE_SILENCE_SECONDS": "24"]).look == .seconds(2))
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    var naming: [String] = []
    for folder in ["supacode", "supacode-cli", "SupacodeSettingsShared"] {
      let files = try #require(
        FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil))
      for case let file as URL in files where file.pathExtension == "swift" {
        let source = try String(contentsOf: file, encoding: .utf8)
        guard source.contains("KAGE_GATE_SILENCE_SECONDS") else { continue }
        naming.append(file.lastPathComponent)
        let code = source.split(separator: "\n").filter { !$0.contains("///") }.joined(separator: "\n")
        let released =
          code.split(separator: "#else").dropFirst().joined()
          + code.prefix(upTo: try #require(code.range(of: "#if DEBUG")).lowerBound)
        #expect(!released.contains("KAGE_GATE_SILENCE_SECONDS"), "\(file.lastPathComponent)")
      }
    }
    #expect(naming == ["DeviceSilenceLimits+Debug.swift"])
  }

  @Test func aGateLeavesOnceNothingArrivedForTheWholeLimit() throws {
    let bench = SilenceBench()
    #expect(try bench.isArmed())
    #expect(try bench.staysThrough(Self.looks - 1))
    #expect(try !bench.stays())
  }

  @Test func oneLookShortOfTheLimitChangesNothing() throws {
    let bench = SilenceBench()
    #expect(try bench.isArmed())
    for _ in 0..<4 {
      #expect(try bench.staysThrough(Self.looks - 1))
      #expect(try bench.stays(moving: true))
    }
    #expect(try bench.staysThrough(Self.looks - 1))
    #expect(try !bench.stays())
  }

  @Test func aTimerThatNeverMovedEndsNothing() throws {
    #expect(try SilenceBench().staysThrough(Self.long))
  }

  @Test func twoChangesArentEnough() throws {
    let bench = SilenceBench()
    for _ in 0..<2 { #expect(try bench.stays(moving: true)) }
    #expect(try bench.staysThrough(Self.long))
  }

  @Test func changesWithAGapArentEnough() throws {
    let bench = SilenceBench()
    for _ in 0..<5 {
      for _ in 0..<2 { #expect(try bench.stays(moving: true)) }
      #expect(try bench.stays())
    }
    #expect(try bench.staysThrough(Self.long))
  }

  @Test func aTimerThatCantBeReadEndsNothingAndIsTrustedAnewOnlyAfterThreeChanges() throws {
    let bench = SilenceBench()
    #expect(try bench.isArmed())
    bench.becomes(nil)
    #expect(try bench.staysThrough(Self.long))
    bench.becomes(7)
    #expect(try bench.staysThrough(Self.long))
    #expect(try bench.isArmed())
    #expect(try bench.staysThrough(Self.looks - 1))
    #expect(try !bench.stays())
  }

  @Test func afterInputThatDidntMoveTheTimerItIsNeverTrustedAgain() throws {
    let bench = SilenceBench()
    #expect(try bench.isArmed())
    #expect(try bench.stays(sending: true))
    for _ in 0..<3 {
      #expect(try bench.isArmed())
      #expect(try bench.staysThrough(Self.long))
    }
  }

  @Test func inputThatMovedTheTimerIsOnlyASignOfLife() throws {
    let bench = SilenceBench()
    #expect(try bench.isArmed())
    #expect(try bench.staysThrough(Self.looks - 1))
    #expect(try bench.stays(moving: true, sending: true))
    #expect(try bench.staysThrough(Self.looks - 1))
    #expect(try !bench.stays())
  }

  @Test func inputThatWaitsIsReadBeforeTheLookThatWouldEndTheGate() throws {
    let bench = SilenceBench()
    #expect(try bench.isArmed())
    #expect(try bench.staysThrough(Self.looks - 1))
    bench.sleepsOrWaits(DeviceSilenceLimits.standard.look)
    bench.moves()
    try bench.sends()
    #expect(bench.wait() == true)
    #expect(bench.wait() == false)
  }

  @Test func timeTheMacSleptDoesntCount() throws {
    let bench = SilenceBench()
    #expect(try bench.isArmed())
    for _ in 0..<Self.long { #expect(bench.wait() == false) }
    let clock: () -> SuspendingClock.Instant = DeviceConnectionSilence(timer: { nil }).now
    #expect(clock() <= .now)
  }

  @Test func aGateWithWorkToDoDoesntLook() throws {
    let bench = SilenceBench()
    #expect(try bench.isArmed())
    let before = bench.timesLooked
    bench.sleepsOrWaits(.seconds(3_600))
    #expect(bench.wait(upTo: 0) == false)
    #expect(bench.wait(descriptor: -1) == false)
    #expect(bench.timesLooked == before)
    #expect(bench.wait() == nil)
  }

  @Test func aWaitLastsAsLongAsAsked() throws {
    let bench = SilenceBench()
    let start = ContinuousClock.now
    #expect(bench.wait(upTo: 300) == false)
    bench.sleepsOrWaits(DeviceSilenceLimits.standard.look)
    #expect(bench.wait(upTo: 300) == false)
    #expect(ContinuousClock.now - start >= .milliseconds(600))
  }

  @Test func aGateLooksOnlyEveryFifteenSeconds() throws {
    let bench = SilenceBench()
    let before = bench.timesLooked
    for _ in 0..<59 {
      bench.sleepsOrWaits(.seconds(1))
      _ = bench.wait()
    }
    #expect(bench.timesLooked == before + 3)
  }
}
