import Foundation
import Testing

@testable import KageMobileKit

struct LiveSession {
  let name = "supa-" + UUID().uuidString.lowercased()
  let tab = UUID().uuidString
  let columns: Int
  let rows: Int
  private let bench: ZmxBench

  init(columns: Int = 80, rows: Int = 24, writing pieces: [Data] = [], noisy: Bool = false) async throws {
    self.columns = columns
    self.rows = rows
    bench = try ZmxBench()
    _ = try await bench.report(
      ZmxBench.Ask(session: name, columns: columns, rows: rows, write: pieces, close: false, noisy: noisy))
    try showTab()
  }

  func showTab(isRunning: Bool? = nil, agents: [MacTab.Agent] = []) throws {
    try Self.showTab(
      MacTab(
        id: tab, title: "live", surfaceID: tab, zmxSession: name, isSessionRunning: isRunning, agents: agents),
      in: bench.folder)
  }

  @discardableResult
  func write(_ pieces: Data..., pause: Double? = nil) async throws -> [String] {
    let report = try await report(writing: pieces, pause: pause)
    return report.screens.last.map { $0.lines(rows: report.size[1]) } ?? []
  }

  func lines() async throws -> [String] { try await write() }

  func report(
    writing pieces: [Data] = [], pause: Double? = nil, resize: [Int]? = nil, detach: Bool = false, close: Bool = false
  ) async throws -> ZmxBench.Report {
    try await bench.report(
      ZmxBench.Ask(
        session: name, columns: columns, rows: rows, write: pieces, pause: pause, resize: resize, detach: detach,
        close: close))
  }

  /// The resident memory, in KB, of the zmx the gate runs for an app attached to the session.
  func appAttachMemory() async throws -> Int? {
    try await bench.report(ZmxBench.Ask(session: name, columns: columns, rows: rows, close: false, memory: true))
      .appAttachMemory
  }

  /// Types into the Mac's own window on the session; returns all the session's program has read so far.
  func type(_ bytes: Data) async throws -> Data {
    let ask = ZmxBench.Ask(session: name, columns: columns, rows: rows, type: bytes, close: false)
    return try await bench.report(ask).input
  }

  /// Types the first thing a second window on the session sends while the Mac's own window leads.
  func typeFirstInAnotherWindow(_ bytes: Data) async throws -> ZmxBench.Report {
    try await bench.report(ZmxBench.Ask(session: name, columns: columns, rows: rows, visit: bytes, close: false))
  }

  @discardableResult
  func end() async throws -> ZmxBench.Report { try await report(close: true) }

  func removeTab() { try? FileManager.default.removeItem(at: Self.file(of: tab, in: bench.folder)) }

  static func showTab(_ tab: MacTab, in folder: URL) throws {
    try JSONEncoder().encode(tab).write(to: file(of: tab.id, in: folder), options: .atomic)
  }

  func noteFile(_ kind: String) -> URL { bench.folder.appending(path: "\(name).\(kind)") }

  private static func file(of tab: String, in folder: URL) -> URL { folder.appending(path: "tabs/\(tab).json") }
}

struct MacTab: Encodable {
  struct Agent: Encodable {
    var kind: String
    var activity: String
    var processID: Int?
  }

  var id: String
  var title: String
  var isFocused = false
  var surfaceID: String
  var zmxSession: String?
  var isSessionRunning: Bool?
  var agents: [Agent] = []
}
