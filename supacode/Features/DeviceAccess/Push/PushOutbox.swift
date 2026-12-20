import Foundation

/// One event on its way to the devices, as the file holds it: no words and nothing this Mac could decrypt.
nonisolated struct PushEntry: Codable, Hashable, Sendable {
  nonisolated struct Waiting: Codable, Hashable, Sendable {
    var device: UUID
    var keyID: UUID
    var body: Data
  }

  var id: UUID
  var date: Date
  var kind: DevicePushKind
  var tab: UUID
  var waiting: [Waiting]

  static let lifetime: TimeInterval = 10 * 60
  static let farthestAhead: TimeInterval = 60

  /// Wall-clock time, which goes on while the Mac sleeps.
  func isOld(at now: Date) -> Bool {
    now.timeIntervalSince(date) >= Self.lifetime || date.timeIntervalSince(now) > Self.farthestAhead
  }
}

/// A registration Apple ended, until the device's record says so too.
nonisolated struct PushGone: Codable, Hashable, Sendable {
  var device: UUID
  var registrationID: UUID
  var reason: String
}

/// What the file holds, so that Kage goes on with it after a restart.
nonisolated struct PushOutboxContents: Codable, Hashable, Sendable {
  var entries: [PushEntry] = []
  var gone: [PushGone] = []

  var isEmpty: Bool { entries.isEmpty && gone.isEmpty }
}

nonisolated struct PushDelivery: Hashable, Sendable {
  var event: UUID
  var device: UUID
}

nonisolated struct PushRequest: Hashable, Sendable {
  var id: UUID
  var delivery: PushDelivery
  var registrationID: UUID
  var token: Data
  var environment: DevicePushEnvironment
  var collapseID: UUID
  var expiresAt: Date
  var body: Data
}

nonisolated enum PushAnswer: Hashable, Sendable {
  case over
  case gone(reason: String)
  case later(Date?)
}

/// What the outbox reaches the rest of the Mac through. All of it happens within the step that asks.
struct PushOutboxWorld {
  var now: () -> Date
  var makeID: () -> UUID
  var devices: () throws -> [PairedDevice]
  var whileFree: (_ body: ([PairedDevice]) throws -> Void) throws -> Bool
  var endPush: (_ device: UUID, _ registration: UUID, _ end: DevicePushEnd) throws -> Bool
  var save: (PushOutboxContents) throws -> Void
  var isReady: () -> Bool
  var send: (PushRequest) -> Void
  var log: (String) -> Void
}

/// Brings each event to each device once, see `formal/ios-push/`. Every method is one main-actor step.
@MainActor
final class PushOutbox {
  nonisolated struct Flight: Hashable, Sendable {
    var id: UUID
    var until: Date
  }

  nonisolated struct Turn: Hashable, Sendable {
    var due: Date
    var failures = 0
    var isApples = false
  }

  nonisolated struct State: Hashable, Sendable {
    var entries: [PushEntry] = []
    var words: [UUID: DevicePushMessage] = [:]
    var lookingUp: [UUID: Date] = [:]
    var flights: [PushDelivery: Flight] = [:]
    var tried: Set<PushDelivery> = []
    var turns: [PushDelivery: Turn] = [:]
    var gone: [PushGone] = []
    var lockAt: Date?
    var isUnsaved = false

    var contents: PushOutboxContents { PushOutboxContents(entries: entries, gone: gone) }
  }

  nonisolated static let longestLookup: TimeInterval = 2
  nonisolated static let longestWait: TimeInterval = 30
  nonisolated static let keptByApple: TimeInterval = 60 * 60
  nonisolated static let lockPause: TimeInterval = 0.1
  nonisolated static let pauses: [TimeInterval] = [15, 30, 60, 120]

  private(set) var state: State
  private let world: PushOutboxWorld

  init(world: PushOutboxWorld, state: State = State()) {
    self.world = world
    self.state = state
  }

  nonisolated deinit {}

  func resume(_ contents: PushOutboxContents) {
    state = State(entries: contents.entries, gone: contents.gone)
    forgetWhatIsOver(at: world.now())
  }

  /// The tab says something else than before. Returns the event, when there is one.
  @discardableResult
  func tabChanged(_ tab: UUID, to news: PushNews?, title: String) -> UUID? {
    for entry in state.entries where entry.tab == tab {
      state.lookingUp[entry.id] = nil
    }
    change { $0.removeAll { $0.tab == tab && Self.endsWhenAnswered($0.kind) } }
    guard let news else { return nil }
    return store(news, of: tab, title: title)
  }

  func textFound(_ text: String, for event: UUID) {
    guard state.lookingUp.removeValue(forKey: event) != nil, var words = state.words[event],
      let index = state.entries.firstIndex(where: { $0.id == event })
    else { return }
    words.text = text
    state.words[event] = words
    let keys = publicKeys()
    var entry = state.entries[index]
    entry.waiting = entry.waiting.map { waiting in
      guard let key = keys[waiting.device], key.id == waiting.keyID, let body = seal(words, for: key.data) else {
        return waiting
      }
      return PushEntry.Waiting(device: waiting.device, keyID: waiting.keyID, body: body)
    }
    change { $0[index] = entry }
  }

  func textNotFound(for event: UUID) {
    state.lookingUp[event] = nil
  }

  func answered(_ request: PushRequest, _ answer: PushAnswer) {
    let delivery = request.delivery
    if state.flights[delivery]?.id == request.id { state.flights[delivery] = nil }
    switch answer {
    case .over: end(delivery)
    case .gone(let reason):
      state.gone.append(PushGone(device: delivery.device, registrationID: request.registrationID, reason: reason))
      write()
      putOff(delivery, until: nil)
    case .later(let date): putOff(delivery, until: date)
    }
  }

  /// The Mac woke, the network is back or there is another key: no reason to wait, unless Apple named a time.
  func tryAgain() {
    for (delivery, turn) in state.turns where !turn.isApples {
      state.turns[delivery] = Turn(due: world.now(), failures: turn.failures)
    }
  }

  /// Does what is due and returns when there is something to do again.
  func goOn() -> Date? {
    let now = world.now()
    forgetWhatIsOver(at: now)
    storeGone(at: now)
    sendWhatIsDue(at: now)
    if state.isUnsaved { write() }
    return nextTurn(after: now)
  }
}

extension PushOutbox {
  private nonisolated static func endsWhenAnswered(_ kind: DevicePushKind) -> Bool {
    kind == .question || kind == .permission
  }

  private func store(_ news: PushNews, of tab: UUID, title: String) -> UUID? {
    let event = world.makeID()
    let words = DevicePushMessage(kind: news.kind, tab: tab, title: title, text: news.text ?? news.kind.summary)
    let waiting = publicKeys().sorted { $0.key.uuidString < $1.key.uuidString }.compactMap { device, key in
      seal(words, for: key.data).map { PushEntry.Waiting(device: device, keyID: key.id, body: $0) }
    }
    guard !waiting.isEmpty else { return nil }
    let now = world.now()
    state.words[event] = words
    if news.kind == .finished { state.lookingUp[event] = now.addingTimeInterval(Self.longestLookup) }
    change { $0.append(PushEntry(id: event, date: now, kind: news.kind, tab: tab, waiting: waiting)) }
    return event
  }

  private func publicKeys() -> [UUID: (id: UUID, data: Data)] {
    do {
      let pairs = try world.devices().compactMap { device in
        device.push.map { (device.id, (id: $0.keyID, data: $0.publicKey)) }
      }
      return Dictionary(pairs) { first, _ in first }
    } catch {
      world.log("The devices can't be read")
      return [:]
    }
  }

  private func seal(_ words: DevicePushMessage, for key: Data) -> Data? {
    do {
      return try DevicePushBody.sealed(words, for: key)
    } catch {
      world.log("A message can't be encrypted")
      return nil
    }
  }

  /// The file is written whenever the entries change, and before anything else happens.
  private func change(_ edit: (inout [PushEntry]) -> Void) {
    let before = state.entries
    edit(&state.entries)
    state.entries.removeAll(where: \.waiting.isEmpty)
    guard state.entries != before else { return }
    let events = Set(state.entries.map(\.id))
    let deliveries = Set(state.entries.flatMap { entry in entry.waiting.map { PushDelivery(entry, $0) } })
    state.words = state.words.filter { events.contains($0.key) }
    state.lookingUp = state.lookingUp.filter { events.contains($0.key) }
    state.flights = state.flights.filter { deliveries.contains($0.key) }
    state.turns = state.turns.filter { deliveries.contains($0.key) }
    state.tried.formIntersection(deliveries)
    write()
  }

  private func write() {
    do {
      try world.save(state.contents)
      state.isUnsaved = false
    } catch {
      state.isUnsaved = true
      world.log("The outbox can't be written")
    }
  }

  private func end(_ delivery: PushDelivery) {
    change { entries in
      guard let index = entries.firstIndex(where: { $0.id == delivery.event }) else { return }
      entries[index].waiting.removeAll { $0.device == delivery.device }
    }
  }

  private func forgetWhatIsOver(at now: Date) {
    change { $0.removeAll { $0.isOld(at: now) } }
    state.lookingUp = state.lookingUp.filter { $0.value > now }
    for (delivery, flight) in state.flights where flight.until <= now {
      state.flights[delivery] = nil
      putOff(delivery, until: nil)
    }
  }

  private func putOff(_ delivery: PushDelivery, until date: Date?) {
    let failures = state.turns[delivery]?.failures ?? 0
    guard let lane = deliveries().first(where: { $0.1 == delivery })?.0 else { return }
    let pause = Self.pauses[min(failures, Self.pauses.count - 1)]
    let turn = Turn(
      due: date ?? world.now().addingTimeInterval(pause), failures: failures + 1, isApples: date != nil)
    state.turns[delivery] = turn
    guard !state.tried.contains(delivery) else { return }
    for waiting in neverSent(in: lane) { state.turns[waiting] = turn }
  }

  /// Ends the registration the request was made for, never one the device made since.
  private func storeGone(at now: Date) {
    guard !isLocked(at: now) else { return }
    for gone in state.gone {
      do {
        let isStored = try world.endPush(
          gone.device, gone.registrationID, DevicePushEnd(reason: gone.reason, date: now))
        guard isStored else {
          state.lockAt = now.addingTimeInterval(Self.lockPause)
          return
        }
      } catch {
        world.log("The end of a registration can't be written")
        state.lockAt = now.addingTimeInterval(Self.longestLookup)
        return
      }
      state.gone.removeAll { $0 == gone }
      write()
    }
  }

  private func isGone(_ push: DevicePushRegistration) -> Bool {
    state.gone.contains { $0.registrationID == push.registrationID }
  }

  private func isLocked(at now: Date) -> Bool {
    guard let lockAt = state.lockAt, lockAt > now else {
      state.lockAt = nil
      return false
    }
    return true
  }

  private func sendWhatIsDue(at now: Date) {
    guard world.isReady() else { return }
    var held: Set<Lane> = []
    for (lane, delivery) in deliveries() {
      guard !isLocked(at: now) else { return }
      let isFirst = !state.tried.contains(delivery)
      guard !isFirst || !held.contains(lane) else { continue }
      let turn = isFirst ? firstTurn(in: lane) : state.turns[delivery]?.due
      let isDue = turn.map { $0 <= now } ?? true
      let isSent = isDue && state.flights[delivery] == nil && state.lookingUp[delivery.event] == nil && send(delivery)
      if isFirst, !isSent { held.insert(lane) }
    }
  }

  private nonisolated struct Lane: Hashable {
    var tab: UUID
    var device: UUID
  }

  private func deliveries() -> [(Lane, PushDelivery)] {
    state.entries.flatMap { entry in
      entry.waiting.map { (Lane(tab: entry.tab, device: $0.device), PushDelivery(entry, $0)) }
    }
  }

  private func neverSent(in lane: Lane) -> [PushDelivery] {
    deliveries().filter { $0.0 == lane && !state.tried.contains($0.1) }.map(\.1)
  }

  /// Events of a tab that were never sent take their turn together, so that a new one never waits for an old one.
  private func firstTurn(in lane: Lane) -> Date? {
    let turns = neverSent(in: lane).map { state.turns[$0]?.due }
    return turns.contains(nil) ? nil : turns.compactMap { $0 }.min()
  }

  private func send(_ delivery: PushDelivery) -> Bool {
    var isSent = false
    do {
      let isFree = try world.whileFree { devices in
        guard let device = devices.first(where: { $0.id == delivery.device }) else { return end(delivery) }
        guard let push = device.push, !isGone(push) else { return putOff(delivery, until: nil) }
        isSent = handOver(delivery, to: push)
      }
      if !isFree { state.lockAt = world.now().addingTimeInterval(Self.lockPause) }
    } catch {
      world.log("The devices can't be read")
      putOff(delivery, until: nil)
    }
    return isSent
  }

  private func handOver(_ delivery: PushDelivery, to push: DevicePushRegistration) -> Bool {
    let now = world.now()
    guard let entry = state.entries.first(where: { $0.id == delivery.event }), !entry.isOld(at: now),
      let body = body(of: entry, for: delivery.device, push)
    else { return false }
    let request = PushRequest(
      id: world.makeID(), delivery: delivery, registrationID: push.registrationID, token: push.token,
      environment: push.environment, collapseID: entry.id, expiresAt: entry.date.addingTimeInterval(Self.keptByApple),
      body: body)
    state.flights[delivery] = Flight(id: request.id, until: now.addingTimeInterval(Self.longestWait))
    state.tried.insert(delivery)
    world.send(request)
    return true
  }

  /// What was sealed for a key the device no longer has is sealed again, with the words while they are known.
  private func body(of entry: PushEntry, for device: UUID, _ push: DevicePushRegistration) -> Data? {
    guard let waiting = entry.waiting.first(where: { $0.device == device }) else { return nil }
    guard waiting.keyID != push.keyID else { return waiting.body }
    let words =
      state.words[entry.id]
      ?? DevicePushMessage(kind: entry.kind, tab: entry.tab, title: "Claude", text: entry.kind.summary)
    guard let body = seal(words, for: push.publicKey) else {
      putOff(PushDelivery(event: entry.id, device: device), until: nil)
      return nil
    }
    let sealedAgain = PushEntry.Waiting(device: device, keyID: push.keyID, body: body)
    change { entries in
      guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
      entries[index].waiting = entries[index].waiting.map { $0.device == device ? sealedAgain : $0 }
    }
    return body
  }

  private func nextTurn(after now: Date) -> Date? {
    var dates = state.entries.map { $0.date.addingTimeInterval(PushEntry.lifetime) }
    dates += state.lookingUp.values
    dates += state.flights.values.map(\.until)
    if let lockAt = state.lockAt { dates.append(lockAt) }
    if state.isUnsaved { dates.append(now.addingTimeInterval(Self.longestLookup)) }
    if world.isReady(), state.lockAt == nil {
      dates += deliveries().filter { state.flights[$0.1] == nil }.compactMap { state.turns[$0.1]?.due }
    }
    return dates.min().map { max($0, now) }
  }
}

nonisolated extension PushDelivery {
  init(_ entry: PushEntry, _ waiting: PushEntry.Waiting) {
    self.init(event: entry.id, device: waiting.device)
  }
}
