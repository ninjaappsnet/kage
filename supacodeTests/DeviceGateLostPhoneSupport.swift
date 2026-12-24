import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// A request whose gate waits for the device after it answered.
nonisolated enum WaitingGate: String, CaseIterable, Sendable {
  case typing
  case screen
  case chat
  case startingChat
  case projectFiles
  case namedFiles
  case claudesRequests
  case answeredMessage

  var access: DeviceAccess {
    switch self {
    case .typing, .answeredMessage: .typing
    case .screen, .chat, .startingChat, .projectFiles, .namedFiles, .claudesRequests: .view
    }
  }

  var command: String {
    switch self {
    case .typing: "kage1 type \(DeviceGateHost.session)"
    case .screen: "kage1 watch \(DeviceGateHost.session)"
    case .chat: "kage1 chat \(DeviceGateHost.session)"
    case .startingChat: "kage1 chat \(DeviceGateHost.session) starting"
    case .projectFiles: "kage1 files"
    case .namedFiles: DeviceGateHost.namedCommand
    case .claudesRequests: "kage1 requests \(DeviceGateHost.session)"
    case .answeredMessage: "kage1 say \(DeviceGateHost.session)"
    }
  }
}

/// A phone made of OpenSSH's client: it beats once a second as the app does every ten, and can be stopped in place, so
/// nothing comes from it any more while its connection stays open.
@MainActor
struct BeatingPhone {
  nonisolated struct Gate: Sendable {
    var kind: WaitingGate
    var client: DeviceGateStream
    var process: ProcessIdentity
  }

  let server: DeviceGateSSHServer
  let claude: TalkingClaude
  let kage: PromptKage
  private let clients = LockIsolated<[DeviceGateStream]>([])

  var host: DeviceGateHost { server.host }

  private init(server: DeviceGateSSHServer, claude: TalkingClaude, kage: PromptKage) {
    self.server = server
    self.claude = claude
    self.kage = kage
  }

  static func start(
    limit seconds: Int, _ start: SSHDStart, at address: OwnAddress = .loopback
  ) async throws -> BeatingPhone {
    let kage = try PromptKage()
    let server = try await DeviceGateSSHServer.start(
      adding: ["KAGE_GATE_SILENCE_SECONDS": String(seconds), "SUPACODE_SOCKET_PATH": kage.path], start,
      at: address)
    let host = server.host
    kage.kage.setValue(host.environment["SUPACODE_SOCKET_PATH"] ?? "")
    let phone = BeatingPhone(server: server, claude: try await TalkingClaude.start(in: host), kage: kage)
    try FileManager.default.createDirectory(
      at: phone.conversation.deletingLastPathComponent(), withIntermediateDirectories: true)
    try ClaudeRow.user("made-up question").write(to: phone.conversation)
    return phone
  }

  func stop() {
    for client in clients.value where client.isRunning {
      client.goOn()
      client.stop()
    }
    server.stop()
    kage.stop()
  }

  var conversation: URL {
    host.paths.home.appending(path: ".claude/projects/-tmp-project/\(FakeClaude.first).jsonl")
  }

  /// Opens a connection for one request, or a channel on the shared connection of that name.
  func open(_ kind: WaitingGate, on shared: String? = nil, at address: String = "127.0.0.1") async throws -> Gate {
    let known = processes("gate")
    let options = shared.map { server.arguments(kind.access, ["-T"], control: server.controlPath($0)) }
    let client = try DeviceGateStream(
      DeviceGateSSHServer.ssh,
      (options ?? server.arguments(kind.access, ["-T"] + Self.beats)) + [address, kind.command],
      environment: host.processEnvironment(), lifetime: 600)
    clients.withValue { $0.append(client) }
    try await begin(kind, client, at: address)
    let process = try #require(processes("gate").subtracting(known).first, "no gate for \(kind)")
    return Gate(kind: kind, client: client, process: process)
  }

  func openShared(_ access: DeviceAccess, _ name: String) async throws -> DeviceGateStream {
    let connection = try await server.sharedConnection(access, name, Self.beats, lifetime: 600)
    clients.withValue { $0.append(connection) }
    return connection
  }

  func processes(_ kind: String) -> Set<ProcessIdentity> {
    let folder = host.paths.connections(server.device.id)
    let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return Set(
      files.filter { $0.lastPathComponent.hasPrefix(kind + "-") }.flatMap { file in
        (try? JSONDecoder().decode([ProcessIdentity].self, from: Data(contentsOf: file))) ?? []
      })
  }

  /// What Claude was sent, without the spaces around a paste.
  var messages: [String] { claude.messages.map { $0.trimmingCharacters(in: .whitespaces) } }

  /// The port the phone's end of a connection has.
  func port(_ gate: Gate) async throws -> String {
    let run = try await host.run(
      URL(filePath: "/usr/sbin/lsof"), ["-nP", "-a", "-p", String(gate.client.processID), "-iTCP", "-Fn"])
    let name = try #require(run.output.split(separator: "\n").first { $0.hasPrefix("n") && $0.contains("->") })
    let near = name.prefix(upTo: try #require(name.range(of: "->")).lowerBound)
    return String(try #require(near.split(separator: ":").last))
  }

  /// What a gate left behind: the files below the device's home, the device log's entries and what Kage was asked, each
  /// without the numbers and ids that differ from run to run.
  nonisolated struct Trace: Equatable {
    var files: [String]
    var entries: [String]
    var questions: [String]
  }

  func trace() throws -> Trace {
    let home = host.paths.home.path(percentEncoded: false)
    let files = (FileManager.default.enumerator(atPath: home)?.allObjects ?? []).compactMap { $0 as? String }
    return Trace(
      files: files.map(Self.withoutNumbers).sorted(),
      entries: try host.logText().split(separator: "\n").map { try Self.shape(Data($0.utf8), naming: "event") },
      questions: try kage.heard.value.map { try Self.shape($0, naming: "query") })
  }

  private static func withoutNumbers(_ name: String) -> String {
    name.replacing(/[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}/, with: "id").replacing(/[0-9]+/, with: "n")
  }

  private static func shape(_ json: Data, naming key: String) throws -> String {
    let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
    return "\(object[key] ?? "") \(object.keys.sorted())"
  }

  /// Every number and address in every file below the device's home, without the numbers of the file's own name.
  func wordsOfFiles() -> [URL: Set<String>] {
    let folder = host.paths.home
    let files = (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects ?? [])
    var words: [URL: Set<String>] = [:]
    for case let file as URL in files {
      guard let text = (try? Data(contentsOf: file)).flatMap({ String(bytes: $0, encoding: .utf8) }) else { continue }
      words[file] = Self.numbers(in: text).subtracting(
        Self.numbers(in: file.lastPathComponent.replacing(".", with: " ")))
    }
    return words
  }

  static func numbers(in text: String) -> Set<String> {
    Set(text.split { !$0.isNumber && $0 != "." }.map(String.init))
  }

  func waits(_ seconds: Int, until isTrue: () -> Bool = { false }) async throws -> Bool {
    let end = ContinuousClock.now + .seconds(seconds)
    while !isTrue() {
      guard .now < end else { return false }
      try await ClaudeHookBench.pause(0.25)
    }
    return true
  }

  private static let beats = ["-o", "ServerAliveInterval=1", "-o", "ServerAliveCountMax=100000"]

  private func begin(_ kind: WaitingGate, _ client: DeviceGateStream, at address: String) async throws {
    let hasAnswered: Bool
    switch kind {
    case .typing: hasAnswered = await client.waits { client.bytes.first == DeviceTypingSignal.opened.rawValue }
    case .screen: hasAnswered = await client.waits { !client.bytes.isEmpty }
    case .chat, .startingChat: hasAnswered = await client.waits(for: "made-up question")
    case .claudesRequests: hasAnswered = await client.waits(for: "}\n")
    case .projectFiles:
      try client.send(RemoteFileWire.encodeLine(RemoteFileRequest.hello(id: 1)) + Data("\n".utf8))
      hasAnswered = await client.waits(for: "}\n")
    case .namedFiles:
      try client.send(RemoteFileWire.encodeLine(DeviceNamedFilesRequest.hello(id: 1)) + Data("\n".utf8))
      hasAnswered = await client.waits(for: "}\n")
    case .answeredMessage: hasAnswered = try await isAnswered("a made-up message", client)
    }
    let error = client.errorText.replacing(address, with: "the address")
    try #require(hasAnswered, "\(kind) didn't begin: \(error)")
  }

  @discardableResult
  func say(_ text: String, _ client: DeviceGateStream) throws -> UUID {
    let id = UUID()
    let message = DeviceSayMessage(id: id, conversation: FakeClaude.first + ":12:34", text: text)
    try client.send(DeviceSayWire.line(message))
    return id
  }

  func isAnswered(_ text: String, _ client: DeviceGateStream) async throws -> Bool {
    let id = try say(text, client)
    return await client.waits {
      client.bytes.split(separator: UInt8(ascii: "\n")).contains {
        (try? DeviceSayWire.frame(Data($0))) == .answered(id: id, outcome: .typedAndReturned)
      }
    }
  }
}

nonisolated extension DeviceGateStream {
  func freeze() { kill(processID, SIGSTOP) }
  func goOn() { kill(processID, SIGCONT) }
}
