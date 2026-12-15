import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
final class FakeKage {
  nonisolated let socket: String
  nonisolated let received = LockIsolated<[String]>([])
  private let server: AgentHookSocketServer

  init(at socket: String, snapshot: String = "{}") throws {
    self.socket = socket
    server = AgentHookSocketServer(socketPathOverride: socket)
    try #require(server.socketPath == socket)
    server.onQuery = { [received] resource, _, client in
      received.withValue { $0.append(resource) }
      AgentHookSocketServer.sendQueryResponse(
        clientFD: client, data: resource == "host-snapshot" ? [["json": snapshot]] : [])
    }
    server.onCommand = { [received] url, client in
      received.withValue { $0.append(url.absoluteString) }
      AgentHookSocketServer.sendCommandResponse(clientFD: client, ok: true, error: nil)
    }
  }

  nonisolated deinit {}

  func shutdown() { server.shutdown() }
}

nonisolated struct KageSocketFolder {
  let root: URL

  init() throws {
    root = URL(filePath: "/tmp/ks-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    for name in ["sockets", "home", "gone"] {
      try FileManager.default.createDirectory(at: root.appending(path: name), withIntermediateDirectories: true)
    }
  }

  var sockets: String { root.appending(path: "sockets").path(percentEncoded: false) }

  var home: String { root.appending(path: "home").path(percentEncoded: false) }

  var socketOfThisProcess: String { sockets + "/pid-\(getpid())" }

  func remove() { try? FileManager.default.removeItem(at: root) }
}

nonisolated final class ShortLivedProcess: Sendable {
  let pid: pid_t
  private let process: LockIsolated<Process>
  private let exits: AsyncStream<Void>

  init() throws {
    let process = Process()
    let (exits, exit) = AsyncStream<Void>.makeStream()
    self.exits = exits
    process.executableURL = URL(filePath: "/bin/sleep")
    process.arguments = ["60"]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { _ in exit.finish() }
    try process.run()
    pid = process.processIdentifier
    self.process = LockIsolated(process)
  }

  func end() async {
    process.withValue { if $0.isRunning { $0.terminate() } }
    for await _ in exits {}
  }
}

nonisolated enum KageCLI {
  private static let inheritedPrefixes = ["SUPACODE", "KAGE_", "ZMX", "SSH_", "XDG_"]
  static let launchMarkerVariable = "KAGE_LAUNCH_MARKER_PATH"

  /// Where a command that launches Kage writes `open -a Kage` instead, so no test ever starts the app.
  static func launchMarker(home: String) -> String { home + "/launched" }

  static func environment(socketDirectory: String, home: String, _ extra: [String: String] = [:]) -> [String: String] {
    ProcessInfo.processInfo.environment
      .filter { name, _ in !inheritedPrefixes.contains { name.hasPrefix($0) } }
      .merging([launchMarkerVariable: launchMarker(home: home)]) { _, new in new }
      .merging(extra) { _, new in new }
      .merging(["KAGE_SOCKET_DIRECTORY": socketDirectory, "HOME": home]) { _, new in new }
  }

  @MainActor
  static func run(
    _ arguments: [String], socketDirectory: String, home: String, _ extra: [String: String] = [:]
  ) async throws -> DeviceGateRun {
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    let folder = URL(filePath: home).appending(path: "run-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let files = ["out", "err"].map { folder.appending(path: $0) }
    for file in files { try Data().write(to: file) }
    let process = Process()
    process.executableURL = cli
    process.arguments = arguments
    process.environment = environment(socketDirectory: socketDirectory, home: home, extra)
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = try FileHandle(forWritingTo: files[0])
    process.standardError = try FileHandle(forWritingTo: files[1])
    try await process.runToExit()
    return DeviceGateRun(
      status: process.terminationStatus, output: try String(contentsOf: files[0], encoding: .utf8),
      error: try String(contentsOf: files[1], encoding: .utf8))
  }
}
