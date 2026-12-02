import Foundation

/// What a viewing Mac asks a host through `kage host repo add|clone|home`
/// (socket query `host-repository`). The parameter names are the CLI's
/// (`HostCommand.Repository`); keep both sides in step.
nonisolated struct HostRepositoryRequest: Codable, Equatable, Sendable {
  enum Kind: String, CaseIterable, Codable, Equatable, Sendable {
    case add
    case clone
    case home
  }

  /// Chosen by the viewer and kept across its retries, so the host runs a
  /// request at most once (`HostRepositoryJournal`).
  var operationID: UUID
  /// When the viewer created it; a host never starts a request older than
  /// `HostRepositoryJournal.requestLifetime`.
  var createdAt: Date
  var kind: Kind
  /// `add`: the folder to add, absolute or under `~`.
  var path: String?
  /// `clone`: the remote to clone.
  var url: String?
  /// `clone`: the folder the clone goes into.
  var parent: String?
  /// `clone`: the clone's folder name, the URL's name when nil.
  var name: String?
  /// `clone`: the branch to check out, the remote's default when nil.
  var branch: String?

  static let resource = "host-repository"

  var params: [String: String] {
    var params = [
      "op": operationID.uuidString,
      "createdAt": String(Int(createdAt.timeIntervalSince1970)),
      "kind": kind.rawValue,
    ]
    params["path"] = path
    params["url"] = url
    params["parent"] = parent
    params["name"] = name
    params["branch"] = branch
    return params
  }

  static func parse(_ params: [String: String]) -> Result<Self, RemoteRepositoryInput.Problem> {
    guard let operationID = params["op"].flatMap(UUID.init(uuidString:)) else {
      return .failure(.empty(field: "operation id"))
    }
    guard let seconds = params["createdAt"].flatMap(TimeInterval.init) else {
      return .failure(.empty(field: "creation time"))
    }
    guard let kind = params["kind"].flatMap(Kind.init(rawValue:)) else { return .failure(.empty(field: "kind")) }
    let request = Self(
      operationID: operationID, createdAt: Date(timeIntervalSince1970: seconds), kind: kind, path: params["path"],
      url: params["url"], parent: params["parent"], name: params["name"], branch: params["branch"])
    return request.validated()
  }

  /// The request with its fields checked and trimmed, or the first problem.
  func validated() -> Result<Self, RemoteRepositoryInput.Problem> {
    var checked = Self(operationID: operationID, createdAt: createdAt, kind: kind)
    do {
      switch kind {
      case .add:
        checked.path = try RemoteRepositoryInput.path(path ?? "").get()
      case .clone:
        checked.url = try RemoteRepositoryInput.cloneURL(url ?? "").get()
        checked.parent = try RemoteRepositoryInput.path(parent ?? "").get()
        checked.name = try RemoteRepositoryInput.folderName(name).get()
        checked.branch = try RemoteRepositoryInput.branch(branch).get()
        let derived = checked.name ?? GitClient.humanishName(forCloneURL: checked.url ?? "")
        guard try RemoteRepositoryInput.folderName(derived).get() != nil else { return .failure(.invalidFolderName) }
      case .home:
        break
      }
    } catch let problem as RemoteRepositoryInput.Problem {
      return .failure(problem)
    } catch {
      return .failure(.empty(field: "request"))
    }
    return .success(checked)
  }

  /// The folder that becomes a project: the added path, the cloned folder or home.
  func targetPath(home: String) -> String {
    let path: String
    switch kind {
    case .add:
      path = RemoteRepositoryInput.expand(self.path ?? "", home: home)
    case .clone:
      let parent = RemoteRepositoryInput.expand(self.parent ?? "", home: home)
      path = parent + "/" + folderName
    case .home:
      path = home
    }
    return URL(filePath: path).standardizedFileURL.path(percentEncoded: false).trimmingTrailingSlash
  }

  /// The parent folder a clone lands in, expanded.
  func parentPath(home: String) -> String? {
    guard kind == .clone else { return nil }
    return URL(filePath: RemoteRepositoryInput.expand(parent ?? "", home: home)).standardizedFileURL
      .path(percentEncoded: false).trimmingTrailingSlash
  }

  /// What the new project is called before the host reports it.
  var folderName: String {
    switch kind {
    case .add: URL(filePath: path ?? "").lastPathComponent
    case .clone: name ?? GitClient.humanishName(forCloneURL: url ?? "")
    case .home: "Home"
    }
  }
}

nonisolated extension String {
  fileprivate var trimmingTrailingSlash: String {
    var path = self
    while path.count > 1, path.hasSuffix("/") { path.removeLast() }
    return path
  }
}
