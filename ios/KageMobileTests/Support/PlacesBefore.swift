import Foundation
import Testing
import UIKit

/// Where things stood on the screen at bf24ed8c, before anything gave way to what one writes. ChatSideAsBeforeTests
/// wrote the file itself, on that commit, with KAGE_RECORD_PLACES set.
@MainActor
enum PlacesBefore {
  private static let recorded: [String: CGRect?] = {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "places-before.tsv")
    let rows = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").map {
      $0.split(separator: "\t").map(String.init)
    }
    return Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.count == 2 ? (row[0], frame(row[1])) : nil })
  }()

  /// `down` is how much lower everything stands together, because the bar iOS shows for a hardware keyboard is lower.
  static func isWhereItWas(
    _ thing: String, _ place: CGRect?, _ name: String, on window: UIWindow, down: CGFloat = 0,
    at source: SourceLocation = #_sourceLocation
  ) throws {
    let row = try row(thing, name, window)
    if let path = ProcessInfo.processInfo.environment["KAGE_RECORD_PLACES"] {
      return try write("\(row)\t\(text(place))\n", to: path)
    }
    let before = try #require(recorded[row], "nothing is recorded for \(row)", sourceLocation: source)?
      .offsetBy(dx: 0, dy: down)
    #expect(isAlike(before, place), "\(row): \(text(before)), now \(text(place))", sourceLocation: source)
  }

  /// For a hardware keyboard on an iPad iOS shows a bar of 73 points, one of 74.5, or none. The places were recorded
  /// over the first, so everything stands there, 1.5 points higher or 73 lower, and nowhere between.
  private static let lowerWithoutTheRecordedBar: [CGFloat] = [0, -1.5, 73]

  static func barIsLower(under box: CGRect, _ name: String, on window: UIWindow) throws -> CGFloat {
    guard let before = try recorded[row("box", name, window)] ?? nil else { return 0 }
    let down = box.maxY - before.maxY
    return try #require(lowerWithoutTheRecordedBar.min { abs($0 - down) < abs($1 - down) })
  }

  private static func row(_ thing: String, _ name: String, _ window: UIWindow) throws -> String {
    let screen = try #require(window.windowScene).effectiveGeometry.coordinateSpace.bounds.size
    let device = "\(Int(min(screen.width, screen.height)))x\(Int(max(screen.width, screen.height)))"
    return "\(device), \(name), \(thing)"
  }

  private static func isAlike(_ before: CGRect?, _ now: CGRect?) -> Bool {
    guard let before, let now else { return before == nil && now == nil }
    let differences = [
      before.minX - now.minX, before.minY - now.minY, before.width - now.width, before.height - now.height,
    ]
    return differences.allSatisfy { abs($0) <= 1 }
  }

  private static func text(_ place: CGRect?) -> String {
    place.map { place in
      [place.minX, place.minY, place.width, place.height].map { String(format: "%.1f", $0) }.joined(separator: " ")
    } ?? "none"
  }

  private static func frame(_ text: String) -> CGRect? {
    let numbers = text.split(separator: " ").compactMap { Double($0) }
    guard numbers.count == 4 else { return nil }
    return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
  }

  private static func write(_ line: String, to path: String) throws {
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    let file = try FileHandle(forWritingTo: URL(filePath: path))
    defer { try? file.close() }
    _ = try file.seekToEnd()
    try file.write(contentsOf: Data(line.utf8))
  }
}
