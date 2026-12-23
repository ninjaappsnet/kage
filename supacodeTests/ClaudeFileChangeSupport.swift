import Foundation
import Testing

@testable import supacode

/// A project below a home folder of its own, with what Claude Code would hand Kage's hook for it.
nonisolated struct ClaudeChangeProject {
  let scratch: RemoteFileScratchDirectory
  let home: String
  let project: String

  init() throws {
    scratch = try RemoteFileScratchDirectory()
    home = try scratch.makeDirectory("home")
    project = try scratch.makeDirectory("home/project")
  }

  @discardableResult
  func put(_ name: String, _ bytes: Data) throws -> String {
    let path = try scratch.makeFile("home/project/" + name)
    try bytes.write(to: URL(filePath: path))
    return path
  }

  @discardableResult
  func put(_ name: String, _ text: String) throws -> String { try put(name, Data(text.utf8)) }

  func reader(project: String? = nil) -> ClaudeFileChangeReader {
    ClaudeFileChangeReader(project: project ?? self.project, calls: .live(home: home, users: scratch.path))
  }

  func change(_ message: [String: Any], project: String? = nil) throws -> Outcome {
    reader(project: project).change(of: try JSONSerialization.data(withJSONObject: message))
  }

  func edit(
    _ path: String, _ old: String, _ new: String, all: Bool = false
  ) throws -> Outcome {
    try change(
      Self.message("Edit", ["file_path": path, "old_string": old, "new_string": new, "replace_all": all]))
  }

  func write(_ path: String, _ content: String) throws -> Outcome {
    try change(Self.message("Write", ["file_path": path, "content": content]))
  }

  typealias Outcome = Result<ClaudeFileChange, ClaudeFileChange.Silence>

  static func message(_ tool: String, _ input: [String: Any]) -> [String: Any] {
    [
      "hook_event_name": "PermissionRequest", "tool_name": tool, "tool_input": input, "permission_mode": "default",
      "cwd": "/somewhere/else", "session_id": "made-up", "model": "made-up",
    ]
  }

  func remove() { scratch.remove() }
}

nonisolated extension MacGuardedPlaces.Calls {
  /// The disk as it is, with a made-up user record and a made-up /Users.
  static func live(home: String?, users: String) -> Self {
    Self(look: live.look, target: live.target, home: { home }, users: users)
  }
}

nonisolated extension Result {
  var problem: Failure? {
    if case .failure(let problem) = self { problem } else { nil }
  }
}

nonisolated enum KageSources {
  static let root = URL(filePath: #filePath, directoryHint: .notDirectory)
    .deletingLastPathComponent().deletingLastPathComponent()

  static func changeFiles() throws -> [(name: String, text: String)] {
    let folder = root.appending(path: "supacode/DeviceGate")
    return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      .filter { $0.lastPathComponent.hasPrefix("ClaudeFileChange") || $0.lastPathComponent == "ClaudeLineDiff.swift" }
      .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
  }
}
