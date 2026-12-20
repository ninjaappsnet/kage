import Foundation

/// The app's own source files by name.
enum AppSources {
  static let project = URL(filePath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  static func all() throws -> [String: String] {
    try sources(in: "KageMobileKit").merging(sources(in: "KageMobile")) { $1 }
  }

  private static func sources(in folder: String) throws -> [String: String] {
    let files = FileManager.default.enumerator(at: project.appending(path: folder), includingPropertiesForKeys: nil)
    return try (files?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "swift" }
      .reduce(into: [:]) { $0[$1.lastPathComponent] = try String(contentsOf: $1, encoding: .utf8) }
  }
}
