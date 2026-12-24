import ConcurrencyExtras
import Darwin
import Foundation
import OSLog
import SupacodeSettingsShared
import Testing

@testable import supacode

/// A made-up command goes from the hook through Kage and the gate to a device and its answer back. Afterwards its
/// words are nowhere: not in what Kage and the gate wrote out or logged, not in a file of the home.
@MainActor
@Suite(.serialized)
struct CommandLeavesNoTraceTests {
  private typealias Samples = ClaudeQuestionSamples

  private static let session = DeviceGateHost.session

  private struct Secret {
    let command = "kagecommand\(UUID().uuidString.prefix(8))"
    let folder = "/tmp/kagefolder\(UUID().uuidString.prefix(8))"
    let description = "kagedescription\(UUID().uuidString.prefix(8))"
    let words = "kagewords\(UUID().uuidString.prefix(8))"

    var all: [String] { [command, folder, description, words] }

    func input(more: [String: Any] = [:]) throws -> Data {
      let tool: [String: Any] = ["command": "echo \(command)", "description": description]
      let json = try JSONSerialization.data(withJSONObject: tool.merging(more) { $1 })
      let text = try #require(String(bytes: json, encoding: .utf8))
      return try ClaudeHookBench.commandInput(text, changing: ["cwd": folder])
    }
  }

  static func startHook(_ input: Data, on host: DeviceGateHost, lifetime: Double = 30) throws -> DeviceGateStream {
    let sessions = host.paths.home.appending(path: ".claude/sessions", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    let since = Int64(Date.now.timeIntervalSince1970 * 1000)
    try Data(#"{"status":"waiting","waitingFor":"permission prompt","statusUpdatedAt":\#(since)}"#.utf8)
      .write(to: sessions.appending(path: "\(getpid()).json"))
    let environment = host.processEnvironment([
      "SUPACODE_SURFACE_ID": Samples.tab.uuidString, "CLAUDE_PID": String(getpid()),
      "CLAUDE_CODE_SESSION_ATTENDED": "1", "CLAUDE_CODE_ENTRYPOINT": "cli", "KAGE_SOCKET_PATH_ONLY": "1",
    ])
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let hook = try DeviceGateStream(
      cli, ["host", "claude-request"], environment: environment.filter { $0.key != "CLAUDE_CONFIG_DIR" },
      lifetime: lifetime)
    try hook.send(input)
    try hook.closeInput()
    return hook
  }

  /// Starts the hook again when Kage, which shares this process with every other test, was too slow for it.
  private static func ask(
    _ input: Data, on host: DeviceGateHost, _ requests: ClaudeRequests
  ) async throws -> (hook: DeviceGateStream, request: ClaudeRequest) {
    while true {
      let hook = try startHook(input, on: host)
      while hook.isRunning {
        if let request = requests.list(tab: Samples.tab, withCommands: true).first { return (hook, request) }
        try await ClaudeHookBench.pause(0.05)
      }
    }
  }

  /// Runs the hook of something Kage leaves to the Mac, again as long as Kage was too slow to answer its first
  /// question, and gives back what the hooks wrote.
  static func runSilentHook(_ input: Data, on host: DeviceGateHost) async throws -> [String] {
    let socket = host.root.appending(path: host.socketName).path(percentEncoded: false)
    var errors: [String] = []
    repeat {
      let hook = try startHook(input, on: host)
      defer { hook.stop() }
      #expect(await !hook.waits { !hook.bytes.isEmpty })
      #expect(await hook.exitStatus() == 0)
      errors.append(hook.errorText)
      try #require(await TestKageSocket.hasHeardAll(at: socket))
    } while !host.queries.value.contains { $0["resource"] == ClaudeRequestQuery.ask.rawValue }
    return errors
  }

  static func files(below folder: URL, holding secrets: [String]) -> [String] {
    let paths = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
    return paths.filter { url in
      if secrets.contains(where: url.path.contains) { return true }
      guard let data = try? Data(contentsOf: url) else { return false }
      return secrets.contains { data.range(of: Data($0.utf8)) != nil }
    }
    .map(\.path)
  }

  @concurrent
  nonisolated static func logged(since start: Date) async throws -> [String] {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    return try store.getEntries(at: store.position(date: start)).map(\.composedMessage)
  }

  @Test func theSearchFindsWhatIsThere() async throws {
    let folder = URL(filePath: "/tmp/kn-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder.appending(path: "a"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data("x secret y".utf8).write(to: folder.appending(path: "a/b"))
    #expect(Self.files(below: folder, holding: ["secret"]).count == 1)
    #expect(Self.files(below: folder, holding: ["other"]).isEmpty)
    let start = Date()
    let written = try await StandardOutput.written {
      SupaLogger("NoTrace").info("planted-in-the-output")
      Logger(subsystem: "net.ninjaapps.kage.tests", category: "NoTrace").notice("planted-in-the-log")
    }
    #expect(written.contains("planted-in-the-output"))
    #expect(try await Self.logged(since: start).contains { $0.contains("planted-in-the-log") })
  }

  /// The first list that says the word, and all that the gates before it said, which Kage was too slow for.
  static func openList(
    _ command: String, on host: DeviceGateHost, as device: PairedDevice, until word: String
  ) async throws -> (list: DeviceGateStream, before: [String]) {
    let kageWasTooSlow: Int32 = 69
    var before: [String] = []
    while true {
      let list = try host.openGate(command, as: device, .view)
      if await list.waits(for: word) { return (list, before) }
      guard await list.exitStatus() == kageWasTooSlow else { return (list, before) }
      before += [list.errorText, String(bytes: list.bytes, encoding: .utf8) ?? "\(Array(list.bytes))"]
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [true, false])
  func aCommandLeavesNoTrace(_ isAllowed: Bool) async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let requests = ClaudeRequests(isOn: { false }, allowsCommands: { true })
    host.claudeRequests = requests
    let device = try host.addDevice()
    try await host.startSession()
    let secret = Secret()
    let start = Date()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      let (hook, request) = try await Self.ask(try secret.input(), on: host, requests)
      defer { hook.stop() }
      let (list, before) = try await Self.openList(
        "kage1 requests \(Self.session) commands", on: host, as: device, until: secret.command)
      defer { list.stop() }
      #expect(list.holds(secret.command) && list.holds(secret.description))
      let decision = isAllowed ? ClaudeDecision.allow : .deny(words: secret.words)
      let line = try DeviceClaudeRequestsWire.line(
        ClaudeRequestAnswer(request: request.id, tap: UUID(), decision: decision))
      let answering = try host.openGate("kage1 answer \(Self.session)", as: device, .typing)
      defer { answering.stop() }
      try answering.send(line)
      try answering.closeInput()
      #expect(await answering.waits(for: "\n"))
      #expect(try DeviceClaudeRequestsWire.reply(answering.bytes) == .sent)
      _ = await answering.exit()
      errors = before + [answering.errorText]
      #expect(await hook.waits(for: isAllowed ? #""behavior":"allow""# : secret.words))
      #expect(await hook.exitStatus() == 0)
      try list.closeInput()
      _ = await list.exit()
      errors.append(list.errorText)
      errors.append(hook.errorText)
    }
    let logged = try await Self.logged(since: start)
    for word in secret.all {
      #expect(!written.contains(word), "Kage wrote it out")
      #expect(errors.allSatisfy { !$0.contains(word) }, "a command line tool wrote it out")
      #expect(try !host.logText().contains(word), "the gate logged it")
      #expect(logged.allSatisfy { !$0.contains(word) }, "it was logged")
    }
    let files = Self.files(below: host.root, holding: secret.all)
    #expect(files.isEmpty, "\(files)")
    #expect(try host.logEntries().contains { $0.action == "answer" })
  }

  @Test(.timeLimit(.minutes(1))) func aFieldKageDoesNotKnowIsLoggedByItsNameAlone() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let requests = ClaudeRequests(isOn: { false }, allowsCommands: { true })
    host.claudeRequests = requests
    let secret = Secret()
    var errors: [String] = []
    let written = try await StandardOutput.written {
      errors = try await Self.runSilentHook(try secret.input(more: ["shell_kind": secret.words]), on: host)
    }
    #expect(written.contains("shell_kind"))
    #expect(secret.all.allSatisfy { word in !([written] + errors).contains { $0.contains(word) } })
  }
}

/// What this process, which is Kage here, writes to its standard output meanwhile. It is passed on afterwards.
@MainActor
enum StandardOutput {
  private static var isTaken = false

  static func written(during work: () async throws -> Void) async throws -> String {
    while isTaken { try await ClaudeHookBench.pause(0.02) }
    isTaken = true
    defer { isTaken = false }
    let file = URL(filePath: "/tmp/ko-\(UUID().uuidString.prefix(8))")
    try Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let end = open(file.path, O_WRONLY | O_APPEND)
    fflush(nil)
    let own = dup(STDOUT_FILENO)
    dup2(end, STDOUT_FILENO)
    close(end)
    let result: Result<Void, any Error>
    do { result = .success(try await work()) } catch { result = .failure(error) }
    fflush(nil)
    dup2(own, STDOUT_FILENO)
    close(own)
    let written = try Data(contentsOf: file)
    try FileHandle.standardOutput.write(contentsOf: written)
    try result.get()
    return try #require(String(bytes: written, encoding: .utf8))
  }
}
