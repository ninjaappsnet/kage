import Foundation
import Testing

@testable import KageMobileKit

struct LiveSession {
  let name = "supa-" + UUID().uuidString.lowercased()
  let tab = UUID().uuidString
  let columns: Int
  let rows: Int
  private let bench: ZmxBench

  init(columns: Int = 80, rows: Int = 24, writing pieces: [Data] = []) async throws {
    self.columns = columns
    self.rows = rows
    bench = try ZmxBench()
    _ = try await report(writing: pieces)
    try showTab()
  }

  func showTab(isRunning: Bool? = nil) throws {
    try Self.showTab(
      MacTab(id: tab, title: "live", surfaceID: tab, zmxSession: name, isSessionRunning: isRunning), in: bench.folder)
  }

  @discardableResult
  func write(_ pieces: Data..., pause: Double? = nil) async throws -> [String] {
    try await report(writing: pieces, pause: pause).screens.last.map { $0.lines(rows: rows) } ?? []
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

  @discardableResult
  func end() async throws -> ZmxBench.Report { try await report(close: true) }

  func removeTab() { try? FileManager.default.removeItem(at: Self.file(of: tab, in: bench.folder)) }

  static func showTab(_ tab: MacTab, in folder: URL) throws {
    try JSONEncoder().encode(tab).write(to: file(of: tab.id, in: folder), options: .atomic)
  }

  private static func file(of tab: String, in folder: URL) -> URL { folder.appending(path: "tabs/\(tab).json") }
}

struct MacTab: Encodable {
  var id: String
  var title: String
  var isFocused = false
  var surfaceID: String
  var zmxSession: String?
  var isSessionRunning: Bool?
  var agents: [String] = []
}
