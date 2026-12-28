import Darwin
import Foundation

/// The versions of Claude Code with which approving a plan was tried on this Mac. `scripts/trial-claude-plan.sh` alone
/// writes the file, for its owner; a file that is anything else than expected holds none.
nonisolated struct ClaudePlanVersions: Sendable {
  static let name = "claude-plan-versions.json"
  private static let longest = 16 << 10

  var folder: URL
  var owner = getuid()

  func all() -> [String] {
    let path = folder.appending(path: Self.name, directoryHint: .notDirectory).path(percentEncoded: false)
    let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { return [] }
    defer { close(descriptor) }
    var info = stat()
    guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == owner,
      info.st_mode & (S_IRWXG | S_IRWXO) == 0, info.st_size <= Self.longest
    else { return [] }
    var bytes = [UInt8](repeating: 0, count: Self.longest + 1)
    let count = read(descriptor, &bytes, bytes.count)
    guard count > 0, count <= Self.longest,
      let versions = try? JSONDecoder().decode([String].self, from: Data(bytes.prefix(count))),
      versions.allSatisfy(ClaudePlanApproval.isWholeVersion)
    else { return [] }
    return versions
  }
}
