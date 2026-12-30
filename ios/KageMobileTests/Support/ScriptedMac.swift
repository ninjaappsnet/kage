import ComposableArchitecture
import Foundation
import NIOSSH
import Synchronization
import Testing

@testable import KageMobileKit

final class ScriptedMac: Sendable {
  enum Stage: Hashable {
    case key
    case opening
    case open
  }

  struct Channel {
    var number: Int
    var session: String
    var frames: AsyncThrowingStream<SessionFrame, any Error>.Continuation
    var isOver = false
    var sent = 0
  }

  struct Chat {
    var number: Int
    var session: String
    var lastRow: DeviceChatLastRow?
    var reportsStart = false
    var frames: AsyncThrowingStream<DeviceChatFrame, any Error>.Continuation
    var asks: [DeviceChatAsk] = []
    var isOver = false
  }

  struct Requests {
    var number: Int
    var session: String
    var listsCommands: Bool
    var listsChanges: Bool
    var tellsReasons: Bool
    var listsPlans: Bool
    var listsApprovals: Bool
    var lists: AsyncThrowingStream<ClaudeRequestList, any Error>.Continuation
    var isOver = false
  }

  struct NamedFile: Equatable {
    var session: String
    var file: DeviceNamedFile
  }

  private struct Script {
    var stage: Stage?
    var named: [NamedFile] = []
    var isToldToClose = false
    var attempts = 0
    var link = 0
    var key: CheckedContinuation<DeviceKeys, any Error>?
    var opening: CheckedContinuation<MacLink, any Error>?
    var closing: [CheckedContinuation<Void, Never>] = []
    var asks: [UUID: CheckedContinuation<KageSSHOutput, any Error>] = [:]
    var asked = 0
    var channels: [Channel] = []
    var channelsOpened = 0
    var chats: [Chat] = []
    var requests: [Requests] = []
    var arrivals = 0
    var arrivalsHeard = 0
    var isOutputOnTheWay = false
    var endpoints: [MacEndpoint] = []
    var problems: [String] = []
    var calls = 0
  }

  static let deviceKeys = SoftwareDeviceKeys.make()
  let files = ScriptedFiles()
  /// What the app asks for over `kage1 named`.
  let namedFiles = ScriptedFiles()
  private let holdsKeys: Bool
  private let script = Mutex(Script())

  init(holdsKeys: Bool = false) { self.holdsKeys = holdsKeys }

  var stage: Stage? { script.withLock { $0.stage } }
  var isToldToClose: Bool { script.withLock { $0.isToldToClose } }
  var attempts: Int { script.withLock { $0.attempts } }
  var asked: Int { script.withLock { $0.asked } }
  var asksInFlight: Int { script.withLock { $0.asks.count } }
  var channels: [Channel] { script.withLock { $0.channels.filter { !$0.isOver } } }
  /// Every chat channel the app opened, the closed ones too.
  var allChats: [Chat] { script.withLock { $0.chats } }
  var chats: [Chat] { allChats.filter { !$0.isOver } }
  /// Every `kage1 requests` channel the app opened, the closed ones too.
  var allRequests: [Requests] { script.withLock { $0.requests } }
  var requests: [Requests] { allRequests.filter { !$0.isOver } }
  var hasUnheardArrivals: Bool { script.withLock { $0.arrivals != $0.arrivalsHeard } }
  var isOutputOnTheWay: Bool { script.withLock { $0.isOutputOnTheWay } }
  var endpoints: [MacEndpoint] { script.withLock { $0.endpoints } }
  var problems: [String] { script.withLock { $0.problems } }
  var named: [NamedFile] { script.withLock { $0.named } }
  var calls: Int {
    script.withLock { $0.calls } + [files, namedFiles].map { $0.asks.count + $0.answered }.reduce(0, +)
  }

  var keys: DeviceKeysClient { DeviceKeysClient(keys: { try await self.askForKey() }) }
  var client: MacLinkClient { MacLinkClient(open: { endpoint, key in try await self.open(endpoint, key) }) }

  var clientWithoutKeys: MacLinkClient {
    MacLinkClient(open: { endpoint, key in
      _ = try await self.askForKey()
      return try await self.open(endpoint, key)
    })
  }

  func giveKey() {
    script.withLock { if $0.isToldToClose { $0.stage = nil } }
    takeKey()?.resume(returning: Self.deviceKeys)
  }

  func refuseKey() {
    script.withLock { $0.stage = nil }
    takeKey()?.resume(throwing: DeviceKeyStoreError.accessControl)
  }

  func accept() {
    let (opening, id) = script.withLock { script in
      defer { script.opening = nil }
      script.stage = .open
      script.link += 1
      (script.arrivals, script.arrivalsHeard, script.isOutputOnTheWay) = (0, 0, false)
      return (script.opening, script.link)
    }
    opening?.resume(returning: link(id))
  }

  func refuse(_ error: any Error) {
    let opening = script.withLock { script in
      defer { script.opening = nil }
      script.stage = nil
      return script.opening
    }
    opening?.resume(throwing: error)
  }

  func end() {
    if stage == .opening { return refuse(CancellationError()) }
    let (closing, asks, channels) = script.withLock { script in
      defer {
        script.stage = nil
        script.closing = []
        script.asks = [:]
        script.channels = []
      }
      return (script.closing, script.asks.values, script.channels)
    }
    endChats(throwing: KageSSHError.closed)
    endRequests(throwing: KageSSHError.closed)
    for waiter in closing { waiter.resume() }
    for ask in asks { ask.resume(throwing: KageSSHError.closed) }
    for channel in channels { channel.frames.finish(throwing: KageSSHError.closed) }
  }

  func answer(_ answer: Result<KageSSHOutput, any Error>) {
    let ask = script.withLock { script in
      defer { script.asks = [:] }
      return script.asks.first?.value
    }
    ask?.resume(with: answer)
  }

  func sendPieceOfAnAnswer() { script.withLock { $0.arrivals += 1 } }

  func sendTheOutputOfTheTabLeft() {
    script.withLock { script in
      script.arrivals += 1
      script.isOutputOnTheWay = false
    }
  }

  func send(_ frame: SessionFrame) {
    let frames = script.withLock { script -> AsyncThrowingStream<SessionFrame, any Error>.Continuation? in
      guard let index = script.channels.lastIndex(where: { !$0.isOver }) else { return nil }
      script.channels[index].sent += 1
      script.arrivals += 1
      if frame == .ended { script.channels[index].isOver = true }
      return script.channels[index].frames
    }
    frames?.yield(frame)
    if frame == .ended { frames?.finish() }
  }

  func sendChat(_ frame: DeviceChatFrame) {
    let frames = script.withLock { script in
      script.arrivals += 1
      return script.chats.last { !$0.isOver }?.frames
    }
    frames?.yield(frame)
  }

  /// Kage's whole list for the latest open `kage1 requests` channel.
  func list(_ list: ClaudeRequestList) {
    let lists = script.withLock { script in
      script.arrivals += 1
      return script.requests.last { !$0.isOver }?.lists
    }
    lists?.yield(list)
  }

  func endRequests(throwing error: any Error) {
    let open = requests
    script.withLock { script in
      for index in script.requests.indices { script.requests[index].isOver = true }
    }
    for channel in open { channel.lists.finish(throwing: error) }
  }

  func endChats(throwing error: any Error) {
    let open = chats
    script.withLock { script in
      for index in script.chats.indices { script.chats[index].isOver = true }
    }
    for chat in open { chat.frames.finish(throwing: error) }
  }

  func failChannel() {
    let frames = script.withLock { script -> AsyncThrowingStream<SessionFrame, any Error>.Continuation? in
      guard let index = script.channels.lastIndex(where: { !$0.isOver }) else { return nil }
      script.channels[index].isOver = true
      return script.channels[index].frames
    }
    frames?.finish(throwing: KageSSHError.closed)
  }

  private func takeKey() -> CheckedContinuation<DeviceKeys, any Error>? {
    script.withLock { script in
      defer { script.key = nil }
      return script.key
    }
  }

  private func askForKey() async throws -> DeviceKeys {
    script.withLock { script in
      script.calls += 1
      script.attempts += 1
      if script.stage != nil { script.problems.append("connects before the last connection has closed") }
      if !holdsKeys { script.stage = .key }
      script.isToldToClose = false
    }
    guard holdsKeys else { return Self.deviceKeys }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { key in script.withLock { ($0.key, $0.stage) = (key, .key) } }
    } onCancel: {
      script.withLock { $0.isToldToClose = true }
    }
  }

  private func open(_ endpoint: MacEndpoint, _ key: NIOSSHPrivateKey) async throws -> MacLink {
    script.withLock { script in
      script.calls += 1
      if Task.isCancelled { script.problems.append("opens a connection after leaving") }
      if key.publicKey != Self.deviceKeys.view.signingKey.publicKey { script.problems.append("uses another key") }
      script.endpoints.append(endpoint)
    }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { opening in
        script.withLock { ($0.opening, $0.stage) = (opening, .opening) }
      }
    } onCancel: {
      script.withLock { $0.isToldToClose = true }
    }
  }

  private func link(_ id: Int) -> MacLink {
    MacLink(
      run: { request, _ in try await self.run(request, on: id) },
      watch: { session in self.watch(session, on: id) },
      chat: { session, lastRow, reportsStart in self.chat(session, lastRow, reportsStart, on: id) },
      close: {
        self.script.withLock { script in
          script.calls += 1
          if script.link == id { script.isToldToClose = true }
        }
        await self.untilEnded(id)
      },
      closed: { await self.untilEnded(id) },
      files: { self.files.client },
      named: { session, file in
        self.script.withLock { $0.named.append(NamedFile(session: session, file: file)) }
        return self.namedFiles.named
      },
      type: { _ in
        self.script.withLock { $0.problems.append("attaches over the view connection") }
        throw KageSSHError.closed
      },
      say: { _, _, _ in
        self.script.withLock { $0.problems.append("sends a message over the view connection") }
        throw KageSSHError.closed
      },
      upload: { _, _, _ in
        self.script.withLock { $0.problems.append("sends an image over the view connection") }
        throw KageSSHError.closed
      },
      traffic: {
        self.script.withLock { script in
          guard script.link == id else { return 0 }
          script.arrivalsHeard = script.arrivals
          return script.arrivals
        }
      },
      requests: requests(on: id),
      answer: { _, _, _ in
        self.script.withLock { $0.problems.append("answers Claude over the view connection") }
        throw KageSSHError.closed
      })
  }

  private func requests(
    on id: Int
  ) -> @Sendable (String, Bool, Bool, Bool, Bool, Bool) -> AsyncThrowingStream<ClaudeRequestList, any Error> {
    { session, listsCommands, listsChanges, tellsReasons, listsPlans, listsApprovals in
      let (stream, lists) = AsyncThrowingStream.makeStream(of: ClaudeRequestList.self)
      let index = self.script.withLock { script in
        script.calls += 1
        if script.link != id || script.stage != .open {
          script.problems.append("lists Claude's requests on a connection that is over")
        }
        script.requests.append(
          Requests(
            number: script.requests.count + 1, session: session, listsCommands: listsCommands,
            listsChanges: listsChanges, tellsReasons: tellsReasons, listsPlans: listsPlans,
            listsApprovals: listsApprovals, lists: lists))
        return script.requests.count - 1
      }
      lists.onTermination = { _ in
        self.script.withLock { script in
          script.calls += 1
          script.requests[index].isOver = true
        }
      }
      return stream
    }
  }

  private func untilEnded(_ id: Int) async {
    await withCheckedContinuation { waiter in
      let isOver = script.withLock { script in
        guard script.link == id, script.stage == .open else { return true }
        script.closing.append(waiter)
        return false
      }
      if isOver { waiter.resume() }
    }
  }

  private func run(_ request: DeviceGateRequest, on id: Int) async throws -> KageSSHOutput {
    let call = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { ask in
        let isOver = script.withLock { script in
          script.calls += 1
          script.asked += 1
          if request != .snapshot { script.problems.append("asks for \(request)") }
          if script.link != id || script.stage != .open {
            script.problems.append("asks on a connection that is over")
          }
          if !script.asks.isEmpty { script.problems.append("asks for a snapshot while one is in flight") }
          guard !Task.isCancelled else { return true }
          script.asks[call] = ask
          return false
        }
        if isOver { ask.resume(throwing: CancellationError()) }
      }
    } onCancel: {
      script.withLock { $0.asks.removeValue(forKey: call) }?.resume(throwing: CancellationError())
    }
  }

  private func chat(
    _ session: String, _ lastRow: DeviceChatLastRow?, _ reportsStart: Bool, on id: Int
  ) -> MacChat {
    let (stream, frames) = AsyncThrowingStream.makeStream(of: DeviceChatFrame.self)
    let index = script.withLock { script in
      script.calls += 1
      if script.link != id || script.stage != .open {
        script.problems.append("opens a chat on a connection that is over")
      }
      script.chats.append(
        Chat(
          number: script.chats.count + 1, session: session, lastRow: lastRow, reportsStart: reportsStart,
          frames: frames))
      return script.chats.count - 1
    }
    frames.onTermination = { _ in
      self.script.withLock { script in
        script.calls += 1
        script.chats[index].isOver = true
      }
    }
    return MacChat(
      frames: stream,
      ask: { ask in
        self.script.withLock { script in
          script.calls += 1
          if script.chats[index].isOver { script.problems.append("asks on a chat channel that is over") }
          script.chats[index].asks.append(ask)
        }
      })
  }

  private func watch(_ session: String, on id: Int) -> AsyncThrowingStream<SessionFrame, any Error> {
    let (stream, frames) = AsyncThrowingStream.makeStream(of: SessionFrame.self)
    let number = script.withLock { script in
      script.calls += 1
      script.channelsOpened += 1
      if script.link != id || script.stage != .open { script.problems.append("watches on a connection that is over") }
      script.channels.append(Channel(number: script.channelsOpened, session: session, frames: frames))
      return script.channelsOpened
    }
    frames.onTermination = { _ in
      self.script.withLock { script in
        script.calls += 1
        if script.channels.contains(where: { $0.number == number && $0.sent > 0 && !$0.isOver }) {
          script.isOutputOnTheWay = true
        }
        script.channels.removeAll { $0.number == number }
      }
    }
    return stream
  }
}

final class RecordedScreens: Sendable {
  private let shown = Mutex<[PairedMac.ID: [SessionFrame]]>([:])

  var client: TerminalScreensClient {
    TerminalScreensClient(
      apply: { mac, frame in
        self.shown.withLock { shown in
          if case .screen = frame { shown[mac] = [] }
          shown[mac, default: []].append(frame)
        }
      },
      clear: { mac in self.shown.withLock { $0[mac] = nil } },
      bytes: { _, _ in Data() })
  }

  func shown(on mac: PairedMac.ID) -> [SessionFrame] { shown.withLock { $0[mac] ?? [] } }
}

extension SessionFrame {
  static func screen(_ text: String) -> SessionFrame {
    .screen(DeviceWatchScreen(rows: 24, columns: 80, content: Data(text.utf8)))
  }

  static func output(_ text: String) -> SessionFrame { .output(Data(text.utf8)) }
}

extension PairedMac {
  static func studio(_ name: String = "Studio", id: UUID = UUID(), address: String = "192.0.2.1") -> PairedMac {
    PairedMac(
      id: id, macName: name,
      endpoint: MacEndpoint(
        addresses: [address], port: 22, user: "someone",
        hostKeys: ["ssh-ed25519 " + Data(name.utf8).base64EncodedString()]),
      pairedAt: Date(timeIntervalSince1970: 1_800_000_000))
  }
}

extension MacSnapshot {
  static let firstTab = "0B6C3F0E-52B5-4B52-9E57-0E6D6A2B9A11"
  static let secondTab = "1C7D4F1F-63C6-4C63-8F68-1F7E7B3CAB22"

  static func studio(firstRuns: Bool? = true, secondRuns: Bool? = true, name: String = "Studio") -> MacSnapshot {
    MacSnapshot(
      machineName: name,
      repositories: [
        Project(
          id: "/app", name: "app",
          worktrees: [
            Worktree(
              id: "/app", name: "main", branch: "main",
              tabs: [
                Tab(id: firstTab, title: "claude", session: session(firstTab), isSessionRunning: firstRuns),
                Tab(id: secondTab, title: "zsh", session: session(secondTab), isSessionRunning: secondRuns),
              ])
          ])
      ])
  }

  static func session(_ tab: Tab.ID) -> String { "supa-" + tab.lowercased() }

  var answer: KageSSHOutput {
    let worktrees = repositories.map { project in
      project.worktrees.map { worktree -> [String: Any] in
        [
          "newTabClaudeAccountID": worktree.newTabClaudeAccountID ?? NSNull(),
          "id": worktree.id, "name": worktree.name, "branch": worktree.branch ?? "",
          "path": worktree.path ?? NSNull(),
          "tabs": worktree.tabs.map { tab -> [String: Any] in
            var fields: [String: Any] = ["id": tab.id, "title": tab.title]
            fields["agents"] = tab.agents.map { ["kind": $0.kind, "activity": $0.activity.name] }
            fields["zmxSession"] = tab.session
            fields["isSessionRunning"] = tab.isSessionRunning
            fields["subagents"] = tab.subagents.map {
              ["count": $0.count, "descriptions": $0.descriptions] as [String: Any]
            }
            return fields
          },
        ]
      }
    }
    var fields: [String: Any] = [
      "machineName": machineName,
      "repositories": zip(repositories, worktrees).map { project, worktrees in
        [
          "id": project.id, "name": project.name, "worktrees": worktrees,
          "workspaceID": project.workspaceID ?? NSNull(),
        ]
          as [String: Any]
      },
    ]
    fields["workspaces"] = workspaces?.map { ["id": $0.id, "name": $0.name] }
    fields["listsClaudesCommands"] = listsClaudesCommands
    fields["listsClaudesChanges"] = listsClaudesChanges
    fields["tellsClaudesReasons"] = tellsClaudesReasons
    fields["listsClaudesPlans"] = listsClaudesPlans
    fields["listsPlanApprovals"] = listsPlanApprovals
    if let claudeAccounts {
      fields["claudeAccounts"] = claudeAccounts.map {
        ["id": $0.id, "name": $0.name, "menuTitle": $0.name, "isDefault": $0.isDefault] as [String: Any]
      }
    }
    let json = try? JSONSerialization.data(withJSONObject: fields)
    return KageSSHOutput(exitStatus: 0, output: json ?? Data())
  }
}

extension MacSnapshot.Activity {
  fileprivate var name: String {
    switch self {
    case .awaitingInput: "awaitingInput"
    case .busy: "busy"
    case .idle: "idle"
    case .error: "error"
    case .compacting: "compacting"
    case .unknown(let name): name
    }
  }
}

enum Settled {
  private static let quietTurns = 24

  @MainActor
  static func after(_ calls: () -> Int) async {
    var last = calls()
    var quiet = 0
    while quiet < quietTurns {
      guard uncheckedUseMainSerialExecutor else {
        Issue.record("Settled.after needs the main serial executor: give the suite the trait .onMainSerialExecutor")
        return
      }
      await Task.yield()
      let now = calls()
      quiet = now == last ? quiet + 1 : 0
      last = now
    }
  }
}
