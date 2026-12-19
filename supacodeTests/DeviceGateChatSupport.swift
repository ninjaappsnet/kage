import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// The kernel hides the environment of programs that belong to macOS, so it runs a copy signed ad hoc.
@MainActor
struct FakeClaude {
  nonisolated static let first = "AAAAAAAA-0000-4000-8000-000000000001"
  nonisolated static let second = "AAAAAAAA-0000-4000-8000-000000000002"

  let process: Process
  let folder: URL

  var pid: pid_t { process.processIdentifier }

  static func start(
    in host: DeviceGateHost, session: String = DeviceGateHost.session, program: String = "claude",
    folder: URL? = nil, environment: [String: String] = [:]
  ) async throws -> FakeClaude {
    let home = host.paths.home.appending(path: ".claude", directoryHint: .isDirectory)
    let config = folder ?? home
    for name in ["sessions", "projects/-tmp-project", "projects/-tmp-other"] {
      try FileManager.default.createDirectory(at: config.appending(path: name), withIntermediateDirectories: true)
    }
    let copy = host.root.appending(path: "bin-\(UUID().uuidString.prefix(8))/" + program)
    try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: URL(filePath: "/bin/sleep"), to: copy)
    let signed = try await host.run(
      URL(filePath: "/usr/bin/codesign"), ["--force", "--sign", "-", copy.path(percentEncoded: false)])
    try #require(signed.status == 0, "\(signed.error)")
    let process = Process()
    process.executableURL = copy
    process.arguments = ["600"]
    var variables = ["SUPACODE_SURFACE_ID": String(session.dropFirst("supa-".count)).uppercased()]
    if folder != nil { variables["CLAUDE_CONFIG_DIR"] = config.path(percentEncoded: false) }
    process.environment = variables.merging(environment) { _, new in new }.filter { !$0.value.isEmpty }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    host.sessionProcesses.withValue { $0 += [ProcessIdentity.of(process.processIdentifier)].compactMap { $0 } }
    return FakeClaude(process: process, folder: config)
  }

  func isIn(_ sessionID: String, startedAt: Date = .now) throws {
    let json: [String: Any] = [
      "pid": Int(pid), "sessionId": sessionID, "startedAt": startedAt.timeIntervalSince1970 * 1000,
    ]
    try JSONSerialization.data(withJSONObject: json)
      .write(to: folder.appending(path: "sessions/\(pid).json"), options: .atomic)
  }

  func conversation(_ sessionID: String, project: String = "-tmp-project") -> URL {
    folder.appending(path: "projects/\(project)/\(sessionID).jsonl")
  }

  func write(_ rows: Data..., to sessionID: String) throws {
    let url = conversation(sessionID)
    if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { try Data().write(to: url) }
    let file = try FileHandle(forWritingTo: url)
    try file.seekToEnd()
    try file.write(contentsOf: rows.reduce(Data(), +))
    try file.close()
  }

  func found(in session: String = DeviceGateHost.session, home: URL) -> ClaudeProcess? {
    ClaudeProcess(pid, session: session, home: home)
  }
}

extension DeviceGateHost {
  func lists(_ claude: pid_t?, kind: String = "claude", in session: String = DeviceGateHost.session) {
    listed.withValue { snapshot in
      for index in snapshot.repositories[0].worktrees[0].tabs.indices
      where snapshot.repositories[0].worktrees[0].tabs[index].zmxSession == session {
        snapshot.repositories[0].worktrees[0].tabs[index].agents = [
          HostSnapshot.Agent(kind: kind, activity: "busy", processID: claude)
        ]
      }
    }
  }

  func chat(
    _ device: PairedDevice, _ access: DeviceAccess = .view, in session: String = DeviceGateHost.session,
    lastRow: DeviceChatLastRow? = nil
  ) throws -> DeviceGateStream {
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    return try DeviceGateStream(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", access.rawValue],
      environment: processEnvironment([
        "SSH_ORIGINAL_COMMAND": DeviceGateRequest.chat(session: session, lastRow: lastRow).command
      ]))
  }
}

nonisolated extension DeviceGateStream {
  var frames: [DeviceChatFrame] {
    bytes.split(separator: UInt8(ascii: "\n")).compactMap { try? DeviceChatWire.frame(Data($0)) }
  }

  func ask(_ ask: DeviceChatAsk) throws { try send(DeviceChatWire.line(ask)) }
}

nonisolated extension DeviceChatFrame {
  var page: DeviceChatPage? {
    switch self {
    case .opened(let page), .added(let page), .older(let page): page
    case .details, .unreadable, .ended: nil
    }
  }
}
