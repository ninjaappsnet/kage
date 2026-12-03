import Foundation

/// What a viewing Mac may ask a host to add or clone. Checked on this Mac
/// before anything is sent and again on the host before anything runs, so
/// nothing that reaches ssh or git can read as an option or shell text.
nonisolated enum RemoteRepositoryInput {
  enum Problem: Error, Equatable, Sendable {
    case empty(field: String)
    case controlCharacters(field: String)
    case leadingHyphen(field: String)
    case notAbsolutePath
    case unsupportedURL
    case credentialsInURL
    case invalidFolderName
    case invalidBranch

    var message: String {
      switch self {
      case .empty(let field): "Enter a \(field)."
      case .controlCharacters(let field): "The \(field) contains control characters."
      case .leadingHyphen(let field): "The \(field) can't start with \"-\"."
      case .notAbsolutePath: "Use a full path on the host, starting with / or ~."
      case .unsupportedURL: "Use an https://, ssh://, git:// or git@host:path URL."
      case .credentialsInURL:
        "Remove the user name or token from the URL. The host clones with its own git login."
      case .invalidFolderName: "The folder name can't contain \"/\" or be \".\" or \"..\"."
      case .invalidBranch: "That isn't a valid branch name."
      }
    }
  }

  static func path(_ raw: String) -> Result<String, Problem> {
    let path = raw.trimmingCharacters(in: .whitespaces)
    if let problem = commonProblem(path, field: "path") { return .failure(problem) }
    guard path.hasPrefix("/") || path == "~" || path.hasPrefix("~/") else { return .failure(.notAbsolutePath) }
    return .success(path)
  }

  static func cloneURL(_ raw: String) -> Result<String, Problem> {
    let url = raw.trimmingCharacters(in: .whitespaces)
    if let problem = commonProblem(url, field: "URL") { return .failure(problem) }
    guard !url.contains(where: \.isWhitespace), isSupportedRemote(url) else { return .failure(.unsupportedURL) }
    guard GitClient.cloneCredentials(of: url) == nil else { return .failure(.credentialsInURL) }
    return .success(url)
  }

  static func folderName(_ raw: String?) -> Result<String?, Problem> {
    let name = (raw ?? "").trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty else { return .success(nil) }
    if let problem = commonProblem(name, field: "folder name") { return .failure(problem) }
    guard !name.contains("/"), name != ".", name != ".." else { return .failure(.invalidFolderName) }
    return .success(name)
  }

  static func branch(_ raw: String?) -> Result<String?, Problem> {
    let branch = (raw ?? "").trimmingCharacters(in: .whitespaces)
    guard !branch.isEmpty else { return .success(nil) }
    if let problem = commonProblem(branch, field: "branch") { return .failure(problem) }
    let forbidden: Set<Character> = ["~", "^", ":", "?", "*", "[", "\\"]
    guard !branch.contains(where: { $0.isWhitespace || forbidden.contains($0) }), !branch.contains(".."),
      !branch.hasSuffix("/"), !branch.hasSuffix(".lock")
    else { return .failure(.invalidBranch) }
    return .success(branch)
  }

  /// `~` and `~/…` resolved against the host's home folder.
  static func expand(_ path: String, home: String) -> String {
    if path == "~" { return home }
    if path.hasPrefix("~/") { return home + String(path.dropFirst(1)) }
    return path
  }

  private static func commonProblem(_ value: String, field: String) -> Problem? {
    if value.isEmpty { return .empty(field: field) }
    if value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
      return .controlCharacters(field: field)
    }
    if value.hasPrefix("-") { return .leadingHyphen(field: field) }
    return nil
  }

  private static func isSupportedRemote(_ url: String) -> Bool {
    let lowered = url.lowercased()
    if ["https://", "http://", "ssh://", "git://"].contains(where: lowered.hasPrefix) {
      guard let components = URLComponents(string: url), let host = components.host, !host.isEmpty else {
        return false
      }
      return !readsAsOption(host) && !readsAsOption(components.user ?? "")
    }
    guard !lowered.contains("://"), !lowered.contains("::") else { return false }
    // scp-like `user@host:path` or `host:path`; a colon after the first slash is a local path.
    guard let colon = url.firstIndex(of: ":") else { return false }
    let hostPart = url[..<colon]
    let path = url[url.index(after: colon)...]
    let host = hostPart.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false).last ?? ""
    return !hostPart.isEmpty && !hostPart.contains("/") && !path.isEmpty && !host.isEmpty
      && !readsAsOption(hostPart) && !path.hasPrefix("-")
  }

  /// A host or user git would hand to ssh as an option: any "@"-separated part
  /// starting with "-" once brackets and percent escapes are taken away.
  private static func readsAsOption(_ text: some StringProtocol) -> Bool {
    let decoded = (String(text).removingPercentEncoding ?? String(text)).replacing("[", with: "")
    return decoded.split(separator: "@", omittingEmptySubsequences: false).contains { $0.hasPrefix("-") }
  }
}
