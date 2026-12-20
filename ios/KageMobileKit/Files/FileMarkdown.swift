import Foundation

/// Files that are shown formatted.
enum FileMarkdown {
  private static let extensions: Set = ["md", "markdown", "mdown", "mkd"]

  static func isNamedLikeOne(_ name: String) -> Bool {
    extensions.contains((name as NSString).pathExtension.lowercased())
  }
}
