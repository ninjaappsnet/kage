import Foundation

/// Part of a video a message names. It says its place and which version of the file it is of, so that parts of two
/// files never come together.
nonisolated struct DeviceVideoPiece: Codable, Equatable, Sendable {
  static let largest: Int64 = 1 << 20

  var data: Data
  var offset: Int64
  /// Of the whole file.
  var size: Int64
  var version: String
}

/// The videos that can be read in pieces: what iOS plays.
nonisolated enum DeviceVideo {
  static let largestFile: Int64 = 500 << 20

  static func isNamedLikeOne(_ path: String) -> Bool {
    ["mp4", "mov", "m4v"].contains((path as NSString).pathExtension.lowercased())
  }
}

nonisolated extension RemoteFileError {
  static let fileChanged = RemoteFileError(code: .conflict, message: "The file changed.")
}
