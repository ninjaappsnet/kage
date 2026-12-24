import Foundation
import SupacodeSettingsShared

@testable import supacode

/// What Claude Code 2.1.358 makes of the settings `mcp add-json` gets, as probe/judge.sh of the contract measures it.
nonisolated enum ClaudeStandIn {
  /// Nil when it refuses them.
  static func saved(_ settings: JSONValue) -> JSONValue? {
    guard let fields = settings.objectValue else { return nil }
    let type = fields["type"]
    if type == "http" || type == "streamable-http" || type == "sse" || type == "ws" {
      guard fields["url"]?.stringValue != nil else { return nil }
      var saved = fields.filter { ["type", "url", "headers"].contains($0.key) }
      if type == "streamable-http" { saved["type"] = "http" }
      return .object(saved)
    }
    guard type == nil || type == "stdio", let command = fields["command"]?.stringValue, !command.isEmpty else {
      return nil
    }
    var saved = fields.filter { ["type", "command", "args", "env"].contains($0.key) }
    if let args = saved["args"] {
      guard case .array = args else { return nil }
    } else {
      saved["args"] = []
    }
    if let environment = saved["env"]?.objectValue, environment.values.contains(where: { $0.stringValue == nil }) {
      return nil
    }
    return .object(saved)
  }
}
