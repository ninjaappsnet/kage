import Foundation

@testable import supacode

nonisolated struct DeviceWatchExplorer {
  struct Piece: Sendable {
    var bytes: [UInt8]
    var isTelling: Bool

    static func quiet(_ text: String) -> Piece { Piece(bytes: Array(text.utf8), isTelling: false) }
    static func telling(_ text: String) -> Piece { Piece(bytes: Array(text.utf8), isTelling: true) }
  }

  struct Script: Sendable {
    var name: String
    var before: [UInt8]
    var pieces: [Piece]
    var sizes = 3
    var captures = true
  }

  static let scripts = [
    Script(
      name: "a full sequence between two texts", before: Array("ab".utf8),
      pieces: [.telling("x"), .quiet("y"), .telling("\u{1B}[1m"), .quiet("z")]),
    Script(
      name: "inside a colour", before: Array("ab\u{1B}[3".utf8),
      pieces: [.telling("1"), .telling("mred"), .telling("\u{1B}[0"), .quiet("m")]),
    Script(
      name: "inside a title", before: Array("ab\u{1B}]0;ti".utf8),
      pieces: [.telling("t"), .quiet("le"), .telling("\u{7}cd"), .quiet("e")]),
    Script(
      name: "inside a character", before: [0x61, 0xF0, 0x9F],
      pieces: [Piece(bytes: [0x98, 0x80], isTelling: true), .telling("a"), .telling("\u{1B}7")]),
    Script(
      name: "inside a device string holding a bell", before: Array("ab\u{1B}P+q5".utf8),
      pieces: [.telling("\u{7}"), .quiet("4e"), .telling("\u{1B}"), .quiet("\\c")]),
    Script(
      name: "between an escape and its end", before: Array("ab\u{1B}".utf8), pieces: [.telling("8"), .quiet("\r\n")]),
    Script(
      name: "on the alternate screen", before: Array("ab\u{1B}[?1049hfull".utf8),
      pieces: [.telling("\u{1B}[1m"), .telling("\u{1B}[?1049l"), .quiet("sh"), .telling("\u{1B}[?1049h\u{1B}[?47l")]),
    Script(
      name: "a zmx without captures", before: Array("ab\u{1B}[3".utf8),
      pieces: [.telling("\u{1B}[1m"), .quiet("ab"), .telling("\u{1B}[?1049l"), .quiet("c")], captures: false),
  ]

  enum Kind: Hashable, Sendable {
    case output
    case info
    case plain
    case history
    case visible
    case whole
    case end
  }

  struct Sent: Hashable, Sendable {
    var kind: Kind
    var position: Int
    var size: Int
  }

  struct Phone: Hashable, Sendable {
    var size: Int
    var drawn: Int
    var position: Int
    var since: Int
    var unfinished: Data
  }

  struct World: Hashable, Sendable {
    var follower = DeviceScreenFollower()
    var now: ContinuousClock.Instant
    var position = 0
    var size = 1
    var asks: [Kind] = []
    var wire: [Sent] = []
    var requests = 0
    var isFollowing = false
    var hasEnded = false
    var isOver = false
    var phone: Phone?
  }

  enum Action: Hashable, Sendable {
    case write
    case resize
    case end
    case answer
    case read
    case wait
  }

  struct Broken: Error {
    var property: String
    var detail: String
  }

  private let start = ContinuousClock.now
  static let showNow = Data("\u{1B}[?2026l".utf8)

  let script: Script
  private let unfinished: [Data]
  private(set) var visited = 0
  private(set) var screens = 0
  private(set) var lastWords = 0
  private(set) var failure: String?
  private(set) var mostRequests = 0

  init(script: Script) {
    self.script = script
    unfinished = (0...script.pieces.count).map { count in
      var tracker = DeviceEscapeTracker()
      tracker.consume(Data([0x18] + script.before + script.pieces.prefix(count).flatMap(\.bytes)))
      return tracker.unfinished
    }
  }

  mutating func explore(limit: Int = 1_000_000) {
    var first = World(now: start)
    var known: [World: Int] = [:]
    var worlds: [World] = []
    var origins: [(parent: Int, action: Action)?] = []
    do {
      try apply(first.follower.start(), reading: nil, to: &first)
    } catch {
      failure = "start: \(error)"
      return
    }
    known[first] = 0
    worlds.append(first)
    origins.append(nil)
    var next = 0
    while next < worlds.count {
      let index = next
      next += 1
      do {
        try checkRest(worlds[index])
        for action in actions(worlds[index]) {
          var world = worlds[index]
          do {
            try take(action, in: &world)
            try check(world)
          } catch {
            failure = "\(error) after \(Self.path(to: index, origins) + [action])"
            return
          }
          guard known[world] == nil else { continue }
          known[world] = worlds.count
          worlds.append(world)
          origins.append((index, action))
          mostRequests = max(mostRequests, world.requests)
        }
      } catch {
        failure = "\(error) after \(Self.path(to: index, origins))"
        return
      }
      guard worlds.count < limit else {
        failure = "no end after \(limit) states"
        return
      }
    }
    visited = worlds.count
  }

  private static func path(to index: Int, _ origins: [(parent: Int, action: Action)?]) -> [Action] {
    var path: [Action] = []
    var index = index
    while let origin = origins[index] {
      path.append(origin.action)
      index = origin.parent
    }
    return path.reversed()
  }

  private func actions(_ world: World) -> [Action] {
    guard !world.isOver else { return [] }
    var actions: [Action] = []
    if !world.hasEnded {
      if world.position < script.pieces.count { actions.append(.write) }
      if world.size < script.sizes { actions.append(.resize) }
      if !world.asks.isEmpty { actions.append(.answer) }
      actions.append(.end)
    }
    if !world.wire.isEmpty { actions.append(.read) }
    if world.follower.deadline != nil, !world.isFollowing || world.phone?.size != world.size { actions.append(.wait) }
    return actions
  }

  private mutating func take(_ action: Action, in world: inout World) throws {
    let size = Self.terminalSize(world.size)
    switch action {
    case .write:
      world.position += 1
      world.wire.append(Sent(kind: .output, position: world.position, size: world.size))
    case .resize: world.size += 1
    case .end:
      world.hasEnded = true
      world.asks = []
      world.wire.append(Sent(kind: .end, position: world.position, size: world.size))
    case .answer:
      let kind = world.asks.removeFirst()
      guard script.captures || ![.plain, .history, .visible].contains(kind) else { return }
      world.wire.append(Sent(kind: kind, position: world.position, size: world.size))
    case .read:
      let sent = world.wire.removeFirst()
      if sent.kind == .end { return try finish(world.follower.end(), in: &world) }
      let steps = world.follower.receive(message(sent), at: world.now) { _ in size }
      try apply(steps, reading: sent, to: &world)
    case .wait:
      guard let deadline = world.follower.deadline else { return }
      world.now = deadline
      let steps = world.follower.tick(at: world.now) { _ in size }
      if world.isFollowing {
        guard world.follower.deadline == world.now.advanced(by: DeviceScreenFollower.standstill) else {
          throw Broken(property: "CatchesUp", detail: "a new size went unnoticed")
        }
        world.isFollowing = false
      }
      try apply(steps, reading: nil, to: &world)
    }
  }

  private mutating func apply(_ steps: [DeviceScreenFollower.Step], reading sent: Sent?, to world: inout World) throws {
    let wasFollowing = world.isFollowing
    if wasFollowing, sent?.kind == .output { world.isFollowing = false }
    for step in steps {
      switch step {
      case .ask(let message):
        let kind = try Self.kind(message)
        if !world.hasEnded { world.asks.append(kind) }
        if kind == .plain || (kind == .whole && sent?.kind != .info) { world.requests += 1 }
      case .show(.screen, let payload): try show(payload, reading: sent, in: &world)
      case .show(.output, let payload): try follow(payload, reading: sent, wasFollowing: wasFollowing, in: &world)
      case .show(.ended, _): throw Broken(property: "SomeoneAnswers", detail: "ended while the session runs")
      }
    }
  }

  private mutating func show(_ payload: Data, reading sent: Sent?, in world: inout World) throws {
    guard let sent, sent.kind == .visible || sent.kind == .whole, let screen = DeviceWatchScreen(payload: payload)
    else { throw Broken(property: "SomeoneAnswers", detail: "a screen nobody drew") }
    let parts = DeviceScreenParts(plain: plain(sent), history: history(sent), visible: alone(sent))
    let contents = [parts.joined(rows: Self.terminalSize(sent.size).rows), alone(sent)].map { $0 + Self.showNow }
    guard let content = contents.first(where: { screen.content.starts(with: $0) }) else {
      throw Broken(
        property: "HistoryFits", detail: "\(sent) became \(String(bytes: screen.content, encoding: .utf8) ?? "")")
    }
    let size = screen.rows - Self.terminalSize(0).rows
    guard size == sent.size else {
      throw Broken(property: "OneSize", detail: "drawn at \(sent.size), shown at \(size)")
    }
    guard sent.position >= world.phone?.position ?? 0 else {
      throw Broken(property: "OutputFollows", detail: "an older screen")
    }
    world.phone = Phone(
      size: size, drawn: sent.size, position: sent.position, since: sent.position,
      unfinished: screen.content.dropFirst(content.count))
    world.isFollowing = true
    screens += 1
  }

  private func follow(_ payload: Data, reading sent: Sent?, wasFollowing: Bool, in world: inout World) throws {
    guard wasFollowing, let sent, sent.kind == .output, var phone = world.phone else {
      throw Broken(property: "OutputFollows", detail: "an output nobody waits for")
    }
    let piece = script.pieces[sent.position - 1]
    guard payload == Data(piece.bytes), sent.position == phone.position + 1, sent.size == phone.drawn, !piece.isTelling
    else {
      throw Broken(property: "OutputFollows", detail: "\(sent) on \(phone)")
    }
    phone.position = sent.position
    world.phone = phone
    world.isFollowing = true
  }

  private mutating func finish(_ steps: [DeviceScreenFollower.Step], in world: inout World) throws {
    guard steps.last == .show(.ended, Data()) else { throw Broken(property: "CatchesUp", detail: "no end") }
    if steps.count > 1 {
      guard let phone = world.phone else { throw Broken(property: "OutputFollows", detail: "words without a screen") }
      let words = script.pieces[phone.position..<world.position].flatMap(\.bytes)
      guard steps.dropLast() == [.show(.output, Data(words))] else {
        throw Broken(property: "OutputFollows", detail: "\(steps) on \(phone)")
      }
      world.phone?.position = world.position
      lastWords += 1
    }
    guard world.phone == nil || world.phone?.position == world.position else {
      throw Broken(property: "NothingLostAtTheEnd", detail: "\(String(describing: world.phone)) of \(world.position)")
    }
    world = World(now: start, hasEnded: true, isOver: true)
  }

  private func check(_ world: World) throws {
    let told = script.pieces.prefix(world.position).count(where: \.isTelling)
    guard world.requests <= world.size + told else {
      throw Broken(property: "NoNeedlessScreens", detail: "\(world.requests) requests")
    }
    let coming = world.asks + world.wire.map(\.kind)
    let last = coming.count { $0 == .visible || $0 == .whole }
    guard last <= 1, !world.isFollowing || !coming.contains(where: { ![.output, .info, .end].contains($0) }) else {
      throw Broken(property: "NoStaleAnswers", detail: "\(coming)")
    }
    if world.isFollowing, world.wire.isEmpty, world.phone?.position != world.position {
      throw Broken(property: "NothingMissed", detail: "\(String(describing: world.phone)) of \(world.position)")
    }
  }

  private func checkRest(_ world: World) throws {
    guard !world.isOver, world.asks.isEmpty, world.wire.isEmpty else { return }
    guard world.follower.deadline != nil else {
      throw Broken(property: "SomeoneAnswers", detail: "the gate waits for nothing")
    }
    guard world.isFollowing, let phone = world.phone, phone.size == world.size, unfinished[world.position].isEmpty
    else {
      return
    }
    guard phone.unfinished == unfinished[phone.since] else {
      throw Broken(property: "CatchesUp", detail: "the viewer joined wrong at \(phone.since)")
    }
  }

  private static func terminalSize(_ size: Int) -> DeviceTerminalSize {
    DeviceTerminalSize(rows: 4 + size, columns: 10)
  }

  private static func kind(_ message: ZmxMessage) throws -> Kind {
    let format = message.payload.first
    let rows = message.payload.dropFirst().prefix(4).contains { $0 != 0 }
    switch message.tag {
    case ZmxMessage.Tag.info: return .info
    case ZmxMessage.Tag.history where format == 1: return .whole
    case ZmxMessage.Tag.capture where format == 0 && !rows: return .plain
    case ZmxMessage.Tag.capture where format == 1: return rows ? .history : .visible
    default: throw Broken(property: "AsksOnly", detail: "\(message)")
    }
  }

  private func plain(_ sent: Sent) -> Data { Data((sent.position == 0 ? "" : "v\nw").utf8) }

  private func history(_ sent: Sent) -> Data {
    Data("h\(sent.position),\(sent.size)".utf8) + (sent.position == 0 ? Data() : Data("\r\n".utf8) + alone(sent))
  }

  private func alone(_ sent: Sent) -> Data {
    sent.position == 0 && sent.kind != .whole ? Data() : Data("v\(sent.position),\(sent.size)\r\nw".utf8)
  }

  private func message(_ sent: Sent) -> ZmxMessage {
    switch sent.kind {
    case .output: ZmxMessage(tag: ZmxMessage.Tag.output, payload: Data(script.pieces[sent.position - 1].bytes))
    case .info, .end:
      ZmxMessage(tag: ZmxMessage.Tag.info, payload: Data(count: 8) + Data([7, 0, 0, 0]) + Data(count: 64))
    case .plain: ZmxMessage(tag: ZmxMessage.Tag.capture, payload: plain(sent))
    case .history: ZmxMessage(tag: ZmxMessage.Tag.capture, payload: history(sent))
    case .visible: ZmxMessage(tag: ZmxMessage.Tag.capture, payload: alone(sent))
    case .whole: ZmxMessage(tag: ZmxMessage.Tag.history, payload: alone(sent))
    }
  }
}
