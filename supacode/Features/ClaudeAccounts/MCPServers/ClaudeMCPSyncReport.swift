import Foundation

/// What Settings says about the personal MCP servers, in names only.
nonisolated struct ClaudeMCPSyncReport: Equatable, Sendable {
  enum Part: Hashable, Sendable {
    case words(String)
    /// A command or a path, whole: on a line of its own, for copying.
    case toCopy(String)

    var text: String {
      switch self {
      case .words(let text), .toCopy(let text): text
      }
    }
  }

  struct Line: Hashable, Sendable {
    var parts: [Part]

    init(_ parts: [Part]) { self.parts = parts }
    init(_ words: String) { parts = [.words(words)] }

    var text: String { parts.map(\.text).joined(separator: "\n") }
  }

  var lines: [Line] = []

  init() {}

  init(
    record: ClaudeMCPSyncRecord, removed: ClaudeMCPRemovedServers, accounts: [ClaudeAccount], keptIn file: String
  ) {
    let names = Dictionary(accounts.map { ($0.id, $0.name) }) { first, _ in first }
    func entries(_ isMeant: (ClaudeMCPSyncRecord.Account, String) -> Bool) -> [String: [String]] {
      record.agreed.keys.reduce(into: [:]) { found, server in
        let places = accounts.filter { account in record.accounts[account.id].map { isMeant($0, server) } == true }
        if !places.isEmpty { found[server] = places.map(\.name) }
      }
    }
    let missing = entries { $0.lastRead[$1] == ClaudeMCPMark.nothing }
    lines += Self.grouped(missing.filter { !ClaudeMCPServerName.isForACommand($0.key) })
      .map(Self.missingWithoutACommand)
    lines += Self.grouped(missing.filter { ClaudeMCPServerName.isForACommand($0.key) }).map(Self.missing)
    let unfinished = entries { $0.writing[$1] != nil }
    lines += Self.grouped(unfinished).map { servers, places in
      Line("Kage couldn't add \(Self.list(servers)) to \(Self.list(places)) yet and tries again at every sync.")
    }
    let refused = entries { $0.refused[$1] != nil && $0.refused[$1] == ClaudeMCPMark.of(record.agreed[$1]) }
    lines += Self.grouped(refused.filter { ClaudeMCPServerName.isAccepted($0.key) }).map { servers, places in
      Line(
        "Claude Code refuses the settings of \(Self.list(servers)) in \(Self.list(places)). "
          + "Kage left things as they were there and tries again when the settings change in any account.")
    }
    lines += Self.grouped(refused.filter { !ClaudeMCPServerName.isAccepted($0.key) }).map { servers, places in
      Line(
        "Kage can't copy \(Self.list(servers)) to \(Self.list(places)): a name can only have letters, digits, "
          + "hyphens and underscores, and no hyphen in front.")
    }
    let putBack = record.putBack.map { Event(date: $0.date, server: $0.name, place: names[$0.accountID]) }
    lines += Self.byDay(putBack).map { day in
      Line(
        "On \(day.shown) Kage put \(Self.list(day.servers)) back into \(Self.list(day.places)) from its own record, "
          + "because no account had \(day.servers.count == 1 ? "it" : "them") any more.")
    }
    lines += Self.kept(removed, isHeld: { record.agreed[$0] != nil }, file: file)
  }

  private static func missing(_ servers: [String], _ places: [String]) -> Line {
    let isOne = servers.count == 1
    let pronoun = isOne ? "it" : "them"
    return Line(
      [
        .words(
          "\(isMissing(servers, places)) To have \(pronoun) there again, open a tab with "
            + "\(places.count == 1 ? "that account" : "each of these accounts") and run this with "
            + "\(isOne ? "its settings" : "the settings of each") as JSON, in single quotes, after it:")
      ] + servers.map { .toCopy("claude mcp add-json --scope user \($0)") }
        + [.words("To remove \(pronoun) everywhere, open a tab with each other account and run:")]
        + servers.map { .toCopy("claude mcp remove --scope user \($0)") })
  }

  private static func missingWithoutACommand(_ servers: [String], _ places: [String]) -> Line {
    Line(
      "\(isMissing(servers, places)) Kage shows no command for \(servers.count == 1 ? "it" : "them"), "
        + "because claude mcp takes no such name.")
  }

  private static func isMissing(_ servers: [String], _ places: [String]) -> String {
    let isOne = servers.count == 1
    return "\(list(servers)) \(isOne ? "is" : "are") missing in \(list(places)) and "
      + "\(isOne ? "stays" : "stay") in the other accounts."
  }

  private static func kept(_ removed: ClaudeMCPRemovedServers, isHeld: (String) -> Bool, file: String) -> [Line] {
    func events(_ isMeant: (String, ClaudeMCPRemovedServers.Server.Place) -> Bool) -> [Event] {
      removed.servers.flatMap { server in
        server.places.filter { isMeant(server.name, $0) }
          .map { Event(date: $0.date, server: server.name, place: $0.account) }
      }
    }
    let goneLines = byDay(events { $1.accountID == nil && !isHeld($0) }).map { day in
      Line([
        .words(
          "\(list(day.servers)) \(day.servers.count == 1 ? "is" : "are") in no account any more. "
            + "The last settings are kept until \(until(day.last)) in:"),
        .toCopy(file),
      ])
    }
    let replacedLines = byDay(events { $1.accountID != nil }).map { day in
      Line([
        .words(
          "On \(day.shown) Kage replaced the settings of \(list(day.servers)) in \(list(day.places)). "
            + "The ones before are kept until \(until(day.last)) in:"),
        .toCopy(file),
      ])
    }
    return goneLines + replacedLines
  }

  private struct Event {
    var date: Date
    var server: String
    var place: String?
  }

  private struct Day {
    var shown: String
    var servers: [String]
    var places: [String]
    var last: Date
  }

  /// The last day first. On a day, servers of the same accounts share a line.
  private static func byDay(_ events: [Event]) -> [Day] {
    Dictionary(grouping: events) { Calendar.current.startOfDay(for: $0.date) }
      .sorted { $0.key > $1.key }
      .flatMap { day, events in
        let places = Dictionary(grouping: events, by: \.server)
          .mapValues { Set($0.compactMap(\.place)).sorted() }
        return grouped(places).map { servers, places in
          let last = events.filter { servers.contains($0.server) }.map(\.date).max() ?? day
          return Day(shown: shown(day), servers: servers, places: places, last: last)
        }
      }
  }

  /// Servers of the same accounts share a line.
  private static func grouped(_ places: [String: [String]]) -> [([String], [String])] {
    Dictionary(grouping: places, by: \.value)
      .map { ($0.value.map(\.key).sorted(), $0.key) }
      .sorted { ($0.0.first ?? "") < ($1.0.first ?? "") }
  }

  private static func until(_ date: Date) -> String {
    shown(date.addingTimeInterval(ClaudeMCPRemovedServers.timeKept))
  }

  private static func shown(_ date: Date) -> String { date.formatted(date: .long, time: .omitted) }

  private static func list(_ words: [String]) -> String {
    words.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
  }
}
