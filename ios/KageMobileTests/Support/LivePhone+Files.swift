import ComposableArchitecture
import Foundation

@testable import KageMobileKit

extension LivePhone {
  var files: FilesFeature.State? { store.withState { $0.projects.files } }

  func browse(_ folder: ProjectFolder) {
    store.send(.projects(.filesTapped(FilesFeature.Worktree(mac: mac.id, name: "main", path: folder.path))))
  }
}

extension ProjectFolder {
  /// As large as the app reads: 20 MB that are neither text nor an image.
  func largeFile() throws -> FilesFeature.Place {
    let block = Data((0..<65_536).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 >> 8) })
    var contents = Data(capacity: Int(FileContent.largestImage))
    while contents.count < Int(FileContent.largestImage) { contents.append(block) }
    return FilesFeature.Place(path: try file("large.bin", contents), name: "large.bin", kind: .file)
  }
}
