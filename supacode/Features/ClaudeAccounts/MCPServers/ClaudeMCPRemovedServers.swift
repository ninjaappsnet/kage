import Foundation
import SupacodeSettingsShared

/// The settings Kage took out of an account or replaced there, kept in `~/.config/kage/claude-mcp-removed.json`.
nonisolated struct ClaudeMCPRemovedServers: Codable, Equatable, Sendable {
  static let timeKept: TimeInterval = 90 * 24 * 60 * 60

  struct Server: Codable, Equatable, Sendable {
    struct Place: Codable, Equatable, Sendable {
      var accountID: ClaudeAccountID
      var account: String
      var date: Date
      var wasReplaced: Bool
    }

    var name: String
    var settings: JSONValue
    var places: [Place]
  }

  /// What Kage did on the last day it removed or replaced something, by name only.
  struct Notice: Equatable, Sendable {
    var removed: [String: Int] = [:]
    var replaced: [String: Int] = [:]
    var date: Date
    var keptUntil: Date

    func text(file: String) -> String {
      let done = [
        removed.isEmpty ? nil : "removed \(Self.list(removed, "from"))",
        replaced.isEmpty ? nil : "replaced the settings of \(Self.list(replaced, "in"))",
      ]
      return """
        On \(date.formatted(date: .long, time: .omitted)) Kage \(done.compactMap { $0 }.joined(separator: " and ")). \
        The settings before are kept until \(keptUntil.formatted(date: .long, time: .omitted)) in \(file).
        """
    }

    private static func list(_ counts: [String: Int], _ word: String) -> String {
      counts.sorted { $0.key < $1.key }
        .map { "\($0.key) \(word) \($0.value) \($0.value == 1 ? "account" : "accounts")" }
        .formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }
  }

  var servers: [Server] = []

  /// The same settings are kept once per server, with every account they were taken from.
  mutating func keep(_ settings: JSONValue, of name: String, in account: ClaudeAccount, replaced: Bool, on date: Date) {
    let place = Server.Place(
      accountID: account.id, account: account.name, date: Self.wholeSecond(date), wasReplaced: replaced)
    let mark = ClaudeMCPMark.of(settings)
    if let index = servers.firstIndex(where: { $0.name == name && ClaudeMCPMark.of($0.settings) == mark }) {
      servers[index].places.removeAll { $0.accountID == account.id }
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

  var notice: Notice? {
    guard let last = servers.flatMap(\.places).map(\.date).max() else { return nil }
    func counts(replaced: Bool) -> [String: Int] {
      Dictionary(grouping: servers, by: \.name)
        .mapValues { servers in
          let places = servers.flatMap(\.places).filter {
            $0.wasReplaced == replaced && Calendar.current.isDate($0.date, inSameDayAs: last)
          }
          return Set(places.map(\.accountID)).count
        }
        .filter { $0.value > 0 }
    }
    return Notice(
      removed: counts(replaced: false), replaced: counts(replaced: true), date: last,
      keptUntil: last.addingTimeInterval(Self.timeKept))
  }

  /// As the file keeps it, so a date is the same before and after a save.
  private static func wholeSecond(_ date: Date) -> Date {
    Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
  }
}
