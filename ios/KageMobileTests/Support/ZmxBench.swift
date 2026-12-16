import Foundation
import Testing

@testable import KageMobileKit

struct ZmxBench {
  struct Ask: Encodable {
    var session = "t" + UUID().uuidString.prefix(8).lowercased()
    var columns = 80
    var rows = 24
    var write: [Data] = []
    var pause: Double?
    var resize: [Int]?
    var detach = false
    var type: Data?
    var visit: Data?
    var close = true
    var noisy: Bool?
    var memory: Bool?
  }

  struct Screen: Decodable, Equatable {
    var text: String
    var screen: Data

    func lines(rows: Int) -> [String] {
      let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        .map { String($0.reversed().drop { $0 == " " }.reversed()) }
      return lines + Array(repeating: "", count: max(0, rows - lines.count))
    }
  }

  struct Report: Decodable {
    var screens: [Screen]
    var size: [Int]
    var sizes: [[Int]]
    var input: Data
    var appAttachMemory: Int?
  }

  private struct Problem: Decodable {
    var problem: String?
  }

  let folder: URL

  init() throws { folder = try KageE2E().folder }

  func screens(_ ask: Ask) async throws -> [Screen] { try await report(ask).screens }

  func report(_ ask: Ask) async throws -> Report {
    let id = UUID().uuidString
    let answer = folder.appending(path: id + ".zmx-answer")
    let draft = folder.appending(path: id + ".draft")
    try JSONEncoder().encode(ask).write(to: draft)
    try FileManager.default.moveItem(at: draft, to: folder.appending(path: id + ".zmx-ask"))
    let answered = await FileWatch.until(folder, within: 120) {
      FileManager.default.fileExists(atPath: answer.path)
    }
    try #require(answered, "zmx-bench.py didn't answer within 120 s")
    let reply = try Data(contentsOf: answer)
    if let problem = try JSONDecoder().decode(Problem.self, from: reply).problem { throw MacProblem(reason: problem) }
    return try JSONDecoder().decode(Report.self, from: reply)
  }
}
