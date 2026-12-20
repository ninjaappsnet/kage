import Clocks
import ConcurrencyExtras
import CryptoKit
import Dependencies
import Foundation
import Testing

@testable import supacode

/// A made-up iPhone: it alone can open what is sealed for it.
nonisolated struct PushPhone: Sendable {
  let id = UUID()
  var name = "Phone"
  var token = Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
  var privateKey = Curve25519.KeyAgreement.PrivateKey()

  var publicKey: Data { privateKey.publicKey.rawRepresentation }

  func address(_ environment: DevicePushEnvironment = .production) throws -> DevicePushAddress {
    try #require(DevicePushAddress(token: token, environment: environment, publicKey: publicKey))
  }

  func registration(keyID: UUID = UUID()) -> DevicePushRegistration {
    DevicePushRegistration(
      registrationID: UUID(), token: token, environment: .production, publicKey: publicKey, keyID: keyID)
  }

  func device(_ push: DevicePushRegistration? = nil) throws -> PairedDevice {
    PairedDevice(
      id: id, name: name, viewKey: try DeviceGateHost.makeKey(), typingKey: try DeviceGateHost.makeKey(),
      addedAt: PushBench.start, push: push)
  }

  func open(_ body: Data) throws -> DevicePushMessage {
    let sealed = try JSONDecoder().decode(DevicePushBody.self, from: body).kage
    return try DevicePushBody.message(in: sealed, with: privateKey)
  }
}

nonisolated enum MadeUpAppleKey {
  static let keyID = "ABC123DEFG"
  static let teamID = "TEAM123456"

  static func make(_ key: P256.Signing.PrivateKey = P256.Signing.PrivateKey()) throws -> ApplePushKey {
    try ApplePushKey(file: Data(key.pemRepresentation.utf8), keyID: keyID, teamID: teamID)
  }
}

/// Kage's half of the notifications with made-up devices, a made-up Apple and a clock the test moves.
@MainActor
final class PushBench {
  nonisolated static let start = Date(timeIntervalSince1970: 1_800_000_000)
  nonisolated static let taken = ApplePushReply(status: 200)

  let clock = TestClock()
  var devices: [PairedDevice] = []
  var isLocked = false
  private(set) var timesLooked = 0
  var file = PushOutboxContents()
  var saved: [PushEntry] {
    get { file.entries }
    set { file.entries = newValue }
  }
  var logged: [String] = []
  let sent = LockIsolated<[PushRequest]>([])
  let tokens = LockIsolated<[ApplePushToken]>([])
  let key = LockIsolated<ApplePushKey?>(nil)
  let keyReads = LockIsolated(0)
  var keys: PushKeyClient?
  let reply = LockIsolated<@Sendable (PushRequest, ApplePushToken) async -> ApplePushReply?>({ _, _ in PushBench.taken }
  )
  let answer = LockIsolated<@Sendable (UUID) async -> String?>({ _ in "The answer" })
  let screen = LockIsolated(MacScreen())
  let asleep = LockIsolated<TimeInterval>(0)
  let tab = ClaudeTab(id: UUID(), surface: UUID(), title: "colours · paint")
  private(set) var center: PushCenter!

  init(_ phones: PushPhone...) throws {
    let made = try MadeUpAppleKey.make()
    key.setValue(made)
    devices = try phones.map { try $0.device($0.registration()) }
    launch()
  }

  nonisolated deinit {}

  /// The clock stands still while the Mac sleeps, the date doesn't.
  nonisolated func now() -> Date { Self.start.addingTimeInterval(passed / .seconds(1) + asleep.value) }

  private nonisolated var passed: Duration { TestClock<Duration>.Instant().duration(to: clock.now) }

  /// Kage starts anew with what it left on the disk.
  func launch(storage: PushStorage? = nil) {
    center?.stop()
    center = dependencies { PushCenter(storage: storage ?? self.storage) { self.logged.append($0) } }
    center.start()
  }

  func dependencies<Value>(_ body: () throws -> Value) rethrows -> Value {
    try withDependencies {
      $0.date = DateGenerator { self.now() }
      $0.uuid = UUIDGenerator { UUID() }
      $0.continuousClock = clock
      $0.applePushClient = ApplePushClient { [sent, tokens, reply] request, token in
        sent.withValue { $0.append(request) }
        tokens.withValue { $0.append(token) }
        return await reply.value(request, token)
      }
      $0.claudeAnswerClient = ClaudeAnswerClient { [answer] in await answer.value($0) }
      $0.pushKeyClient =
        keys
        ?? PushKeyClient(
          load: { [key, keyReads] in
            keyReads.withValue { $0 += 1 }
            return key.value
          }, save: { _ in }, remove: {})
      $0.macScreenClient = MacScreenClient { [screen] _ in screen.value }
      $0.claudeNewsClient = ClaudeNewsClient(
        reported: { [weak self] in self?.center.reported($0, in: $1, isOnScreen: $2) },
        promptReturned: { [weak self] in self?.center.promptReturned(in: $0) })
    } operation: {
      try body()
    }
  }

  var storage: PushStorage {
    PushStorage(
      devices: { self.devices },
      whileFree: { body in
        self.timesLooked += 1
        guard !self.isLocked else { return false }
        try body(self.devices)
        return true
      },
      endPush: { device, registration, end in
        guard !self.isLocked else { return false }
        for index in self.devices.indices
        where self.devices[index].id == device && self.devices[index].push?.registrationID == registration {
          self.devices[index].push = nil
          self.devices[index].pushEnd = end
        }
        return true
      },
      load: { self.file },
      save: { self.file = $0 })
  }

  func settle() async {
    for _ in 0..<40 { await Task.yield() }
    await Task.megaYield(count: 5)
  }

  /// In steps, so that what one moment starts is there before the next.
  func pass(_ seconds: Double) async {
    await settle()
    var left = Int((seconds * 1000).rounded())
    let step = max(5_000, left / 200)
    while left > 0 {
      await clock.advance(by: .milliseconds(min(step, left)))
      await settle()
      left -= step
    }
  }

  func say(_ reports: ProgramStatusReport..., in tab: ClaudeTab? = nil) async {
    for report in reports {
      center.reported(report, in: tab ?? self.tab, isOnScreen: { false })
      await settle()
    }
  }

  func answers(_ replies: ApplePushReply?...) {
    let left = LockIsolated(replies)
    reply.setValue { _, _ in left.withValue { $0.isEmpty ? PushBench.taken : $0.removeFirst() } }
  }

  func change(_ phone: PushPhone, _ registration: DevicePushRegistration?) {
    for index in devices.indices where devices[index].id == phone.id { devices[index].push = registration }
  }

  func messages(_ phone: PushPhone) throws -> [DevicePushMessage] {
    try sent.value.filter { $0.delivery.device == phone.id }.map { try phone.open($0.body) }
  }
}

nonisolated extension ProgramStatusReport {
  static func claude(
    _ state: State, _ kind: Kind? = nil, _ message: String? = nil, id: String = ""
  ) -> ProgramStatusReport {
    ProgramStatusReport(state: state, id: id, kind: kind, app: "claude-code", message: message)
  }

  static let question = claude(.blocked, .question, "answer: Which colour? (Red · Green)")
  static let permission = claude(.blocked, .permission, "approve Bash: touch /tmp/made-up")
}
