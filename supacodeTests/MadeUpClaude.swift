import Foundation

@testable import supacode

nonisolated struct MadeUpClaude {
  let link: URL

  init(standardOutput: String = "", standardError: String = "", exit: Int32) throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(path: "kage-made-up-claude-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for (name, text) in [("stdout", standardOutput), ("stderr", standardError), ("status", "\(exit)")] {
      try Data(text.utf8).write(to: folder.appending(path: name))
    }
    link = folder.appending(path: "claude")
    let script = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/made-up-claude")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: script)
  }

  var runner: ClaudeCLIRunner { ClaudeCLIRunner(claude: link) }

  static let loggedOut = """
    {
      "loggedIn": false,
      "authMethod": "none",
      "apiProvider": "firstParty"
    }
    """
  static let loggedIn = #"{"loggedIn": true, "email": "made-up@example.com", "subscriptionType": "max"}"#
}
