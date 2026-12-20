import CryptoKit
import Foundation
import Testing

@testable import supacode

/// Runs the real outbox through every order of what a tab, the devices, Apple and the clock can do, up to a bound.
@MainActor
enum PushOutboxExplorer {
  static func run(news: Int, mishaps: Int, devices: Int) async throws -> (states: Int, problem: String?) {
    let start = PushWorld(phones: try PushWorld.Phones(devices), news: news, mishaps: mishaps)
    var visited: Set = [start.key]
    var frontier = [start]
    while !frontier.isEmpty {
      var next: [PushWorld] = []
      for (index, world) in frontier.enumerated() {
        if index.isMultiple(of: 20) { await Task.yield() }
        for step in world.steps {
          let after = world.after(step)
          if let problem = after.problem { return (visited.count, "\(problem) after \(after.path)") }
          guard visited.insert(after.key).inserted else { continue }
          if let problem = after.drained().problem {
            return (visited.count, "\(problem) after \(after.path), then calm")
          }
          next.append(after)
        }
      }
      frontier = next
    }
    return (visited.count, nil)
  }
}

/// Long walks with more of everything than the search has room for.
extension PushOutboxExplorer {
  static func walk(seed: UInt64, steps: Int) throws -> String? {
    var dice = Dice(state: seed)
    var world = PushWorld(phones: try PushWorld.Phones(2), news: 4, mishaps: 8)
    for _ in 0..<steps {
      guard let step = world.steps.randomElement(using: &dice) else { break }
      world = world.after(step)
      if let problem = world.problem ?? world.drained().problem { return "\(problem) after \(world.path)" }
    }
    return nil
  }

  private struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
      state &+= 0x9E37_79B9_7F4A_7C15
      var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
      mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
      return mixed ^ (mixed >> 31)
    }
  }
}

@MainActor
struct PushWorld {
  enum Step: Hashable {
    case says(DevicePushKind)
    case saysNoNews
    case textIsFound
    case textIsMissing
    case appleTakes(Int)
    case appleAnswers(Int)
    case appleRefuses(Int)
    case appleAsksToWait(Int)
    case appleSaysGone(Int)
    case requestIsLost(Int)
    case registers(Int)
    case registersWithNewKey(Int)
    case turnsOff(Int)
    case isRemoved(Int)
    case lockIsTaken
    case lockIsFree
    case timeComes
    case macSleeps
    case networkReturns
    case kageRestarts
  }

  /// Keys are made once: the search is about orders.
  struct Phones {
    var ids: [UUID]
    var keys: [[Curve25519.KeyAgreement.PrivateKey]]
    var devices: [PairedDevice]

    init(_ count: Int) throws {
      ids = (0..<count).map { UUID(uuidString: "00000000-0000-4000-8000-00000000000\($0)")! }
      keys = (0..<count).map { _ in [.init(), .init()] }
      devices = try ids.map {
        PairedDevice(
          id: $0, name: "Phone", viewKey: try DeviceGateHost.makeKey(), typingKey: try DeviceGateHost.makeKey(),
          addedAt: PushBench.start)
      }
    }
  }

  struct OnTheWay {
    var request: PushRequest
    var isTaken = false
    var sentAt: Date
  }

  struct News {
    var id: UUID
    var kind: DevicePushKind
    var text: String
    var date: Date
    var isAnswered = false
    var targets: Set<UUID>
    var over: Set<UUID> = []
    var shown: Set<UUID> = []
    var started: Set<UUID> = []
    var isLookedUp = false
  }

  struct Key: Hashable {
    var parts: [Int]
    var texts: [String]
  }

  static let tab = UUID(uuidString: "00000000-0000-4000-8000-0000000000AA")!
  private static let found = "Both walls are green now."

  let phones: Phones
  var news: Int
  var mishaps: Int
  private var quits = 1
  private var now = PushBench.start
  private var devices: [PairedDevice]
  private var keyNumbers: [Int]
  private var file = PushOutboxContents()
  private var saved: [PushEntry] { file.entries }
  private var outbox = PushOutbox.State()
  private var onTheWay: [OnTheWay] = []
  private var told: [News] = []
  private var isLocked = false
  private var isInLock = false
  private var isAfterRestart = false
  private var nextTurn: Date?
  private var madeIDs = 0
  private var isCalm = false
  private(set) var path: [Step] = []
  private(set) var problem: String?

  init(phones: Phones, news: Int, mishaps: Int) {
    self.phones = phones
    self.news = news
    self.mishaps = mishaps
    devices = phones.devices
    keyNumbers = phones.ids.map { _ in 0 }
    for index in devices.indices { register(index) }
  }

  // MARK: - What can happen next.

  var steps: [Step] {
    var steps: [Step] = [.saysNoNews]
    if news > 0 { steps += [.says(.question), .says(.finished)] }
    if !outbox.lookingUp.isEmpty { steps += [.textIsFound, .textIsMissing] }
    for index in onTheWay.indices {
      steps += [onTheWay[index].isTaken ? .appleAnswers(index) : .appleTakes(index)]
      if mishaps > 0 { steps.append(.requestIsLost(index)) }
      if mishaps > 0, !onTheWay[index].isTaken {
        steps += [.appleRefuses(index), .appleAsksToWait(index), .appleSaysGone(index)]
      }
    }
    if nextTurn != nil, !(isLocked && outbox.lockAt != nil), mishaps > 0 || !isSomethingOverdue {
      steps.append(.timeComes)
    }
    if isLocked { steps.append(.lockIsFree) }
    if quits > 0 { steps.append(.kageRestarts) }
    guard mishaps > 0 else { return steps }
    for index in devices.indices {
      steps += [.registers(index), .registersWithNewKey(index), .turnsOff(index), .isRemoved(index)]
    }
    steps += [.macSleeps, .networkReturns]
    if !isLocked { steps.append(.lockIsTaken) }
    return steps
  }

  private var isSomethingOverdue: Bool {
    guard let nextTurn else { return false }
    return outbox.flights.values.contains { $0.until <= nextTurn }
  }

  private static func isMishap(_ step: Step) -> Bool {
    switch step {
    case .says, .saysNoNews, .textIsFound, .textIsMissing, .appleTakes, .appleAnswers, .lockIsFree, .timeComes,
      .kageRestarts:
      false
    default: true
    }
  }

  func after(_ step: Step) -> PushWorld {
    let box = Box(self)
    box.world.path.append(step)
    if Self.isMishap(step) || (step == .timeComes && isSomethingOverdue) { box.world.mishaps -= 1 }
    let outbox = PushOutbox(world: box.surroundings, state: outbox)
    run(step, on: outbox, in: box)
    box.world.nextTurn = outbox.goOn()
    box.world.outbox = outbox.state
    box.world.check()
    return box.world
  }

  /// From here on nothing goes wrong: every event has to reach every device that still wants it.
  func drained() -> PushWorld {
    var world = self
    world.isCalm = true
    world.mishaps = .max
    guard !told.contains(where: { !$0.isAnswered && now.timeIntervalSince($0.date) > 300 }) else { return world }
    if world.isLocked { world = world.after(.lockIsFree) }
    for _ in 0..<20 where world.problem == nil {
      while let index = world.onTheWay.firstIndex(where: \.isTaken) { world = world.after(.appleAnswers(index)) }
      while !world.onTheWay.isEmpty {
        world = world.after(.appleTakes(0)).after(.appleAnswers(0))
      }
      guard world.isSomethingLeft, world.nextTurn != nil else { break }
      world = world.after(.timeComes)
    }
    if world.problem == nil, world.isSomethingLeft { world.problem = "something is never sent" }
    return world
  }

  private var isSomethingLeft: Bool {
    told.contains { news in
      !isOver(news)
        && news.targets.subtracting(news.over).contains { id in
          devices.contains { $0.id == id && $0.push != nil }
        }
    }
  }

  private func isOver(_ news: News) -> Bool {
    news.isAnswered || now.timeIntervalSince(news.date) >= PushEntry.lifetime
  }

  // MARK: - Taking a step.

  private func run(_ step: Step, on outbox: PushOutbox, in box: Box) {
    switch step {
    case .says(let kind):
      box.world.news -= 1
      let text = "\(kind) \(told.count)"
      say(kind == .finished ? PushNews(kind: kind) : PushNews(kind: kind, text: text), on: outbox, in: box)
    case .saysNoNews: say(nil, on: outbox, in: box)
    case .textIsFound:
      guard let event = outbox.state.lookingUp.keys.first else { return }
      for index in box.world.told.indices where box.world.told[index].id == event {
        box.world.told[index].isLookedUp = true
      }
      outbox.textFound(Self.found, for: event)
    case .textIsMissing: outbox.state.lookingUp.keys.forEach(outbox.textNotFound)
    case .appleTakes(let index): box.world.take(index)
    case .appleAnswers(let index): answer(index, .over, outbox, box)
    case .appleRefuses(let index): answer(index, .later(nil), outbox, box)
    case .appleAsksToWait(let index): answer(index, .later(now.addingTimeInterval(40)), outbox, box)
    case .appleSaysGone(let index): answer(index, .gone(reason: "Unregistered"), outbox, box)
    case .requestIsLost(let index): box.world.onTheWay.remove(at: index)
    default: runSurroundings(step, on: outbox, in: box)
    }
  }

  private func runSurroundings(_ step: Step, on outbox: PushOutbox, in box: Box) {
    switch step {
    case .registers(let index): box.world.register(index)
    case .registersWithNewKey(let index):
      box.world.keyNumbers[index] = 1 - keyNumbers[index]
      box.world.register(index)
    case .turnsOff(let index): box.world.devices[index].push = nil
    case .isRemoved(let index):
      for news in told.indices { box.world.told[news].targets.remove(devices[index].id) }
      box.world.devices.remove(at: index)
      box.world.keyNumbers.remove(at: index)
    case .lockIsTaken: box.world.isLocked = true
    case .lockIsFree: box.world.isLocked = false
    case .timeComes: box.world.now = max(now, nextTurn ?? now)
    case .macSleeps:
      box.world.now = now.addingTimeInterval(PushEntry.lifetime)
      outbox.tryAgain()
    case .networkReturns: outbox.tryAgain()
    case .kageRestarts:
      box.world.quits -= 1
      box.world.onTheWay = []
      box.world.isAfterRestart = true
      outbox.resume(file)
    default: break
    }
  }

  private mutating func register(_ index: Int) {
    let key = phoneKey(devices[index].id, keyNumbers[index]).publicKey.rawRepresentation
    devices[index].push = DevicePushRegistration(
      registrationID: makeID(), token: Data(makeID().uuidString.utf8), environment: .production, publicKey: key,
      keyID: keyID(devices[index].id, keyNumbers[index]))
  }

  private func say(_ news: PushNews?, on outbox: PushOutbox, in box: Box) {
    for index in told.indices where [.question, .permission].contains(told[index].kind) {
      box.world.told[index].isAnswered = true
    }
    let targets = Set(devices.filter { $0.push != nil }.map(\.id))
    let event = outbox.tabChanged(Self.tab, to: news, title: "colours")
    guard let news else { return }
    guard let event else {
      if !targets.isEmpty { box.world.problem = "an event is lost" }
      return
    }
    box.world.told.append(
      News(id: event, kind: news.kind, text: news.text ?? "Finished", date: now, targets: targets))
  }

  private mutating func take(_ index: Int) {
    onTheWay[index].isTaken = true
    let request = onTheWay[index].request
    for index in told.indices where told[index].id == request.collapseID {
      told[index].shown.insert(request.delivery.device)
    }
  }

  private func answer(_ index: Int, _ answer: PushAnswer, _ outbox: PushOutbox, _ box: Box) {
    let request = box.world.onTheWay.remove(at: index).request
    if answer == .over {
      for index in told.indices where told[index].id == request.delivery.event {
        box.world.told[index].over.insert(request.delivery.device)
      }
    }
    if case .gone = answer { box.world.goneTokens.insert(request.token) }
    outbox.answered(request, answer)
  }

  private var goneTokens: Set<Data> = []

  private mutating func makeID() -> UUID {
    madeIDs += 1
    return UUID(uuidString: String(format: "00000000-0000-4000-9000-%012d", madeIDs))!
  }

  private func phoneKey(_ device: UUID, _ number: Int) -> Curve25519.KeyAgreement.PrivateKey {
    phones.keys[phones.ids.firstIndex(of: device) ?? 0][number]
  }

  private func keyID(_ device: UUID, _ number: Int) -> UUID {
    UUID(uuidString: "00000000-0000-4000-A000-00000000000\((phones.ids.firstIndex(of: device) ?? 0) * 2 + number)")!
  }

  // MARK: - What must hold.

  private mutating func check() {
    if file != outbox.contents { problem = problem ?? "the file holds something else than the memory" }
    for news in told where !isOver(news) {
      let waiting = saved.first { $0.id == news.id }?.waiting.map(\.device) ?? []
      if !news.targets.subtracting(news.over).isSubset(of: waiting) { problem = problem ?? "an event is forgotten" }
    }
    for entry in saved where isOver(told.first { $0.id == entry.id } ?? told[0]) {
      problem = problem ?? "an event that is over stays"
    }
  }

  private mutating func send(_ request: PushRequest) {
    onTheWay.append(OnTheWay(request: request, sentAt: now))
    let device = request.delivery.device
    guard let index = told.firstIndex(where: { $0.id == request.delivery.event }) else {
      problem = "a send about nothing"
      return
    }
    let news = told[index]
    let push = devices.first { $0.id == device }?.push
    let text = push.flatMap { push in
      try? PushPhone(privateKey: phoneKey(device, push.keyID == keyID(device, 1) ? 1 : 0)).open(request.body).text
    }
    let isEarlier = told[..<index].contains {
      !isOver($0) && $0.targets.contains(device) && !$0.over.contains(device) && !$0.started.contains(device)
    }
    let allowed: Set = [
      news.isLookedUp ? Self.found : news.text, isAfterRestart ? news.kind.summary : news.text,
    ]
    let others = onTheWay.dropLast().filter { $0.request.delivery == request.delivery }
    let found: [(Bool, String)] = [
      (!isInLock, "a send without the lock"),
      (push == nil, "a send to a device that is gone or wants nothing"),
      (push?.token != request.token || push?.registrationID != request.registrationID, "a send to an old token"),
      (goneTokens.contains(request.token), "a send to a token Apple said is gone"),
      (news.isAnswered, "a send about an answered question"),
      (isOver(news), "a send of something old"),
      (news.over.contains(device), "a send after Apple took it"),
      (request.collapseID != news.id, "a repeat with another collapse id"),
      (request.expiresAt != news.date.addingTimeInterval(3600), "a request without its end"),
      (!saved.contains { $0.id == news.id }, "a send of something that isn't in the file"),
      (text == nil, "a message the device can't open"),
      (text.map { !allowed.contains($0) } ?? false, "a message with the wrong words: \(text ?? "")"),
      (isEarlier, "a newer event starts before an older one"),
      (others.contains { now.timeIntervalSince($0.sentAt) < PushOutbox.longestWait }, "two requests at once"),
    ]
    problem = problem ?? found.first { $0.0 }?.1
    told[index].started.insert(device)
  }

  // MARK: - When two worlds are the same.

  var key: Key {
    func seconds(_ date: Date?) -> Int { date.map { Int(($0.timeIntervalSince(now) * 10).rounded()) } ?? .min }
    let pushes = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0.push) })
    var parts = [news, mishaps, quits, isLocked ? 1 : 0, isAfterRestart ? 1 : 0, seconds(outbox.lockAt), devices.count]
    var texts: [String] = []
    for device in devices {
      let isGone = device.push.map { goneTokens.contains($0.token) } ?? false
      parts += [phones.ids.firstIndex(of: device.id) ?? 9, device.push == nil ? 0 : 1, isGone ? 1 : 0]
    }
    for news in told where !isOver(news) {
      parts += [-1, DevicePushKind.allCases.firstIndex(of: news.kind) ?? 9, news.isLookedUp ? 1 : 0]
      parts += [seconds(outbox.lookingUp[news.id]), outbox.words[news.id] == nil ? 0 : 1]
      texts.append(news.text)
      for id in phones.ids {
        let delivery = PushDelivery(event: news.id, device: id)
        let waiting = outbox.entries.first { $0.id == news.id }?.waiting.first { $0.device == id }
        let (turn, flight) = (outbox.turns[delivery], outbox.flights[delivery])
        parts += [
          -2, news.targets.contains(id) ? 1 : 0, news.over.contains(id) ? 1 : 0, news.started.contains(id) ? 1 : 0,
          waiting == nil ? 0 : 1, waiting?.keyID == pushes[id]??.keyID ? 1 : 0, outbox.tried.contains(delivery) ? 1 : 0,
          seconds(turn?.due), min(turn?.failures ?? 0, PushOutbox.pauses.count - 1), turn?.isApples == true ? 1 : 0,
          seconds(flight?.until),
          onTheWay.firstIndex { $0.request.id == flight?.id } ?? -1,
        ]
      }
    }
    for item in onTheWay {
      let isCurrent = pushes[item.request.delivery.device]??.registrationID == item.request.registrationID
      parts += [
        -3, told.firstIndex { $0.id == item.request.delivery.event && !isOver($0) } ?? -1,
        phones.ids.firstIndex(of: item.request.delivery.device) ?? 9, item.isTaken ? 1 : 0, isCurrent ? 1 : 0,
        max(-300, seconds(item.sentAt)),
      ]
    }
    for gone in outbox.gone {
      let isCurrent = pushes[gone.device]??.registrationID == gone.registrationID
      parts += [-4, phones.ids.firstIndex(of: gone.device) ?? 9, isCurrent ? 1 : 0]
    }
    return Key(parts: parts, texts: texts)
  }

  // MARK: - The outbox's surroundings.

  @MainActor
  private final class Box {
    var world: PushWorld

    init(_ world: PushWorld) { self.world = world }

    nonisolated deinit {}

    var surroundings: PushOutboxWorld {
      PushOutboxWorld(
        now: { self.world.now },
        makeID: { self.world.makeID() },
        devices: { self.world.devices },
        whileFree: { body in
          guard !self.world.isLocked else { return false }
          self.world.isInLock = true
          defer { self.world.isInLock = false }
          try body(self.world.devices)
          return true
        },
        endPush: { device, registration, _ in
          guard !self.world.isLocked else { return false }
          for index in self.world.devices.indices
          where self.world.devices[index].id == device
            && self.world.devices[index].push?.registrationID == registration
          {
            self.world.devices[index].push = nil
          }
          return true
        },
        save: { self.world.file = $0 },
        isReady: { true },
        send: { self.world.send($0) },
        log: { self.world.problem = self.world.problem ?? "a complaint: \($0)" })
    }
  }
}
