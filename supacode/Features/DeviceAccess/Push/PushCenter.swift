import Dependencies
import Foundation
import Sharing

/// The tab a report came from. ``id`` is what the Mac's snapshot calls it, ``surface`` names its session.
nonisolated struct ClaudeTab: Hashable, Sendable {
  var id: UUID
  var surface: UUID
  var title: String
}

/// What Apple last said about the key.
nonisolated struct PushKeyAnswer: RawRepresentable, Equatable, Sendable {
  var refusal: String?
  var date: Date

  init(refusal: String? = nil, date: Date) {
    self.refusal = refusal
    self.date = date
  }

  init?(rawValue: String) {
    let parts = rawValue.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
    guard parts.count == 2, let seconds = TimeInterval(parts[0]) else { return nil }
    self.init(refusal: parts[1].isEmpty ? nil : String(parts[1]), date: Date(timeIntervalSince1970: seconds))
  }

  var rawValue: String { "\(Int(date.timeIntervalSince1970)) \(refusal ?? "")" }
}

nonisolated extension SharedKey where Self == AppStorageKey<PushKeyAnswer?> {
  static var pushKeyAnswer: Self { appStorage("applePushKeyAnswer") }
}

/// The last notification of each device that Apple refused for good. One it takes for the same device ends that.
nonisolated struct PushRefusals: RawRepresentable, Equatable, Sendable {
  nonisolated struct Refusal: Equatable, Sendable {
    var reason: String
    var date: Date
  }

  private(set) var byDevice: [UUID: Refusal] = [:]

  init() {}

  init(rawValue: String) {
    for entry in rawValue.split(separator: ",") {
      let parts = entry.split(separator: " ").map(String.init)
      guard parts.count == 3, let device = UUID(uuidString: parts[0]), let seconds = TimeInterval(parts[1]) else {
        continue
      }
      byDevice[device] = Refusal(reason: parts[2], date: Date(timeIntervalSince1970: seconds))
    }
  }

  var rawValue: String {
    byDevice.map { "\($0.key.uuidString) \(Int($0.value.date.timeIntervalSince1970)) \($0.value.reason)" }
      .sorted().joined(separator: ",")
  }

  subscript(device: UUID) -> Refusal? {
    get { byDevice[device] }
    set { byDevice[device] = newValue }
  }
}

nonisolated extension SharedKey where Self == AppStorageKey<PushRefusals>.Default {
  static var pushRefusals: Self { Self[.appStorage("applePushRefusals"), default: PushRefusals()] }
}

/// Where the outbox and the devices are kept.
struct PushStorage {
  var devices: () throws -> [PairedDevice]
  var whileFree: (_ body: ([PairedDevice]) throws -> Void) throws -> Bool
  var endPush: (_ device: UUID, _ registration: UUID, _ end: DevicePushEnd) throws -> Bool
  var load: () throws -> PushOutboxContents?
  var save: (PushOutboxContents) throws -> Void
}

/// Turns what Claude's terminals report into notifications on the paired devices.
@MainActor
final class PushCenter {
  private static let keyPause: TimeInterval = 15

  @Dependency(\.applePushClient) private var apple
  @Dependency(\.claudeAnswerClient) private var answers
  @Dependency(\.pushKeyClient) private var keys
  @Dependency(\.continuousClock) private var clock
  @Dependency(\.date) private var date
  @Dependency(\.uuid) private var uuid
  @Shared(.pushKeyAnswer) private var keyAnswer
  @Shared(.pushRefusals) private var refusals

  private let storage: PushStorage
  private let log: (String) -> Void
  private var judge = PushJudge()
  private var token: ApplePushToken?
  private var tokenAt: Date?
  private var isMakingToken = false
  private var timer: Task<Void, Never>?
  private var lookups: [UUID: Task<Void, Never>] = [:]
  private lazy var outbox = makeOutbox()

  init(storage: PushStorage, log: @escaping (String) -> Void) {
    self.storage = storage
    self.log = log
  }

  nonisolated deinit {}

  var entries: [PushEntry] { outbox.state.entries }

  func start() {
    do {
      outbox.resume(try storage.load() ?? PushOutboxContents())
    } catch {
      log("The outbox can't be read")
    }
    goOn()
  }

  func stop() {
    timer?.cancel()
    for lookup in lookups.values { lookup.cancel() }
  }

  func reported(_ report: ProgramStatusReport, in tab: ClaudeTab, isOnScreen: () -> Bool) {
    act(on: judge.judge(report, of: tab.id, isOnScreen: isOnScreen), in: tab)
  }

  func promptReturned(in tab: ClaudeTab) {
    act(on: judge.promptReturned(in: tab.id), in: tab)
  }

  func woke() {
    outbox.tryAgain()
    goOn()
  }

  func keyChanged() {
    token = nil
    tokenAt = nil
    woke()
  }

  private func makeOutbox() -> PushOutbox {
    PushOutbox(
      world: PushOutboxWorld(
        now: { [date] in date.now },
        makeID: { [uuid] in uuid() },
        devices: storage.devices,
        whileFree: storage.whileFree,
        endPush: storage.endPush,
        save: storage.save,
        isReady: { [weak self] in self?.goodToken != nil },
        send: { [weak self] in self?.send($0) },
        log: log))
  }

  private func act(on verdict: PushJudge.Verdict, in tab: ClaudeTab) {
    guard case .changed(let news) = verdict else { return }
    if let event = outbox.tabChanged(tab.id, to: news, title: tab.title), news?.kind == .finished {
      lookUp(event, in: tab)
    }
    goOn()
  }

  private func lookUp(_ event: UUID, in tab: ClaudeTab) {
    lookups[event] = Task { [weak self, answers] in
      let text = await answers.beginning(tab.surface)
      guard !Task.isCancelled, let self else { return }
      if let text { outbox.textFound(text, for: event) } else { outbox.textNotFound(for: event) }
      goOn()
    }
  }

  private func goOn() {
    let next = outbox.goOn()
    for (event, lookup) in lookups where outbox.state.lookingUp[event] == nil {
      lookup.cancel()
      lookups[event] = nil
    }
    makeTokenIfNeeded()
    let dates = [next, outbox.state.entries.isEmpty ? nil : tokenAt].compactMap { $0 }
    wake(at: dates.min())
  }

  private func wake(at next: Date?) {
    timer?.cancel()
    timer = next.map { next in
      let pause = max(0, next.timeIntervalSince(date.now))
      return Task { [weak self, clock] in
        guard (try? await clock.sleep(for: .seconds(pause))) != nil else { return }
        self?.goOn()
      }
    }
  }

  private func send(_ request: PushRequest) {
    guard let token = goodToken else { return }
    Task { [weak self, apple] in
      let reply = await apple.send(request, token)
      self?.arrived(reply, to: request, with: token)
    }
  }

  private func arrived(_ reply: ApplePushReply?, to request: PushRequest, with used: ApplePushToken) {
    let verdict = ApplePushVerdict(reply, now: date.now)
    if used == token { learn(verdict.key) }
    if verdict.answer == .over { remember(verdict.refusal, for: request.delivery.device) }
    outbox.answered(request, verdict.answer)
    goOn()
  }

  private func remember(_ refusal: String?, for device: UUID) {
    if let refusal { log("Apple refused a notification: \(refusal)") }
    let kept = refusal.map { PushRefusals.Refusal(reason: $0, date: date.now) }
    if refusals[device] != kept { $refusals.withLock { $0[device] = kept } }
  }

  private func learn(_ verdict: ApplePushKeyVerdict) {
    switch verdict {
    case .accepted: $keyAnswer.withLock { $0 = PushKeyAnswer(date: date.now) }
    case .refused(let reason): $keyAnswer.withLock { $0 = PushKeyAnswer(refusal: Self.name(reason), date: date.now) }
    case .tokenIsOld: token = nil
    case .unknown: break
    }
  }

  /// Apple's reasons are single words; anything else doesn't come from Apple.
  private static func name(_ reason: String) -> String {
    guard reason.count <= 64, reason.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
      return "unknown"
    }
    return reason
  }

  private var goodToken: ApplePushToken? {
    token.flatMap { $0.isGood(at: date.now) ? $0 : nil }
  }

  private func makeTokenIfNeeded() {
    guard goodToken == nil, !isMakingToken, !outbox.state.entries.isEmpty, tokenAt.map({ $0 <= date.now }) ?? true
    else { return }
    isMakingToken = true
    tokenAt = nil
    Task { [weak self, keys] in
      do {
        let key = try await keys.load()
        self?.makeToken(.success(key))
      } catch {
        self?.makeToken(.failure(error))
      }
    }
  }

  private func makeToken(_ key: Result<ApplePushKey?, any Error>) {
    isMakingToken = false
    do {
      token = try key.get().map { try ApplePushToken(key: $0, now: date.now) }
    } catch {
      log("Apple's key can't be read")
    }
    tokenAt = token == nil ? date.now.addingTimeInterval(Self.keyPause) : nil
    goOn()
  }
}

nonisolated struct ClaudeNewsClient: Sendable {
  var reported: @MainActor @Sendable (ProgramStatusReport, ClaudeTab, _ isOnScreen: () -> Bool) -> Void
  var promptReturned: @MainActor @Sendable (ClaudeTab) -> Void
}

nonisolated extension ClaudeNewsClient: TestDependencyKey {
  static let testValue = ClaudeNewsClient(reported: { _, _, _ in }, promptReturned: { _ in })
}

nonisolated extension DependencyValues {
  var claudeNewsClient: ClaudeNewsClient {
    get { self[ClaudeNewsClient.self] }
    set { self[ClaudeNewsClient.self] = newValue }
  }
}
