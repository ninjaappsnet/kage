import Foundation
import SupacodeSettingsShared

/// Settings of MCP servers that would be lost otherwise, kept in `~/.config/kage/claude-mcp-removed.json`: those
/// Kage replaced in an account, and the last ones of a server that is gone from every account.
nonisolated struct ClaudeMCPRemovedServers: Codable, Equatable, Sendable {
  static let timeKept: TimeInterval = 90 * 24 * 60 * 60

  struct Server: Codable, Equatable, Sendable {
    struct Place: Codable, Equatable, Sendable {
      /// Where Kage replaced them; nil when the server was gone from every account.
      var accountID: ClaudeAccountID?
      var account: String?
      var date: Date
    }

    var name: String
    var settings: JSONValue
    var places: [Place]
  }

  var servers: [Server] = []

  /// The same settings are kept once per server, with every place they were taken from.
  mutating func keep(_ settings: JSONValue, of name: String, replacedIn account: ClaudeAccount?, on date: Date) {
    let place = Server.Place(accountID: account?.id, account: account?.name, date: Self.wholeSecond(date))
    let mark = ClaudeMCPMark.of(settings)
    if let index = servers.firstIndex(where: { $0.name == name && ClaudeMCPMark.of($0.settings) == mark }) {
      servers[index].places.removeAll { $0.accountID == account?.id }
      servers[index].places.append(place)
    } else {
      servers.append(Server(name: name, settings: settings, places: [place]))
    }
  }

  mutating func dropExpired(on date: Date) {
    for index in servers.indices {
      servers[index].places.removeAll { $0.date.addingTimeInterval(Self.timeKept) <= date }
    }
    servers.removeAll(where: \.places.isEmpty)
  }

  /// As the file keeps it, so a date is the same before and after a save.
  private static func wholeSecond(_ date: Date) -> Date {
    Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
  }
}
