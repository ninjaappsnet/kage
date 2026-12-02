import Foundation

/// What the add sheet suggests for a host.
enum RemoteKageAddRepositoryDefaults {
  /// The folder most of the host's projects sit in, else its home folder.
  static func parentFolder(in snapshot: HostSnapshot?) -> String {
    let parents = (snapshot?.repositories ?? []).map { ($0.rootPath as NSString).deletingLastPathComponent }
    var counts: [String: Int] = [:]
    for parent in parents { counts[parent, default: 0] += 1 }
    let best = parents.max { counts[$0, default: 0] < counts[$1, default: 0] }
    return best ?? snapshot?.homePath ?? "~"
  }
}
