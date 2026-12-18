import Foundation

/// Links in a conversation open in the browser, and only web pages do.
enum ChatLinks {
  static func opens(_ url: URL) -> Bool {
    ["http", "https"].contains(url.scheme?.lowercased()) && url.host()?.isEmpty == false
  }
}
