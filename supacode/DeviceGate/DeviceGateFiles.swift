import Foundation

nonisolated struct DeviceGateFiles: Sendable {
  static let largestFile: Int64 = 20 << 20

  var handler: RemoteFileRequestHandler
  private let roots: [String]

  init(
    projectRoots: [String], homes: [String], handler: RemoteFileRequestHandler, links: DeviceOpenFile.Links = .followed
  ) {
    self.handler = handler
    let homePaths = homes.map { DeviceOpenFile.realPlace($0, links: links) ?? $0 }
    roots = projectRoots.compactMap { DeviceOpenFile.realPlace($0, links: links) }.filter { root in
      root != "/" && !homePaths.contains { DeviceOpenFile.contains($0, in: root) }
    }
  }

  struct Answer: Sendable {
    var line: Data
    var isAllowed: Bool
  }

  func answer(_ request: RemoteFileRequest) -> Answer {
    do throws(RemoteFileError) {
      switch request.operation {
      case .hello: return Self.success(request.id, handler.hello())
      case .list:
        let folder = try confined(request.path)
        return Self.success(
          request.id, try folder.list(showHidden: request.showHidden ?? false, isShown: isInsideProject))
      case .stat: return Self.success(request.id, try confined(request.path).stat())
      case .read:
        let file = try confined(request.path)
        return Self.success(request.id, try file.read(maxBytes: min(request.maxBytes ?? 0, Self.largestFile)))
      case .write, .watch, .gitStatus:
        throw Self.notAllowed
      }
    } catch {
      return Answer(
        line: RemoteFileRequestHandler.failure(request.id, error),
        isAllowed: error != Self.notAllowed && error != Self.outside)
    }
  }

  static let notAllowed = RemoteFileError(code: .permission, message: "A paired device can't do that.")
  static let outside = RemoteFileError(code: .permission, message: "Not inside one of this Mac's projects.")

  static func success<Value: Codable & Sendable>(_ id: Int, _ value: Value) -> Answer {
    Answer(line: RemoteFileRequestHandler.success(id, value), isAllowed: true)
  }

  private func confined(_ path: String?) throws(RemoteFileError) -> DeviceOpenFile {
    guard let path, path.hasPrefix("/"), !path.utf8.contains(0) else { throw Self.outside }
    let file: DeviceOpenFile
    do {
      file = try DeviceOpenFile(path)
    } catch {
      let parent = (path as NSString).deletingLastPathComponent
      guard let parentPath = Self.canonicalPath(parent), isInsideProject(parentPath) else { throw Self.outside }
      throw error
    }
    guard isInsideProject(file.place) else { throw Self.outside }
    return file
  }

  func isInsideProject(_ path: String) -> Bool {
    roots.contains { DeviceOpenFile.contains(path, in: $0) }
  }

  static func canonicalPath(_ path: String) -> String? { DeviceOpenFile.realPlace(path) }
}
