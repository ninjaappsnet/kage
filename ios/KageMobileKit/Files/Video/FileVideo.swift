import Foundation
import UniformTypeIdentifiers

/// A video on the Mac that is played from there.
struct FileVideo: Equatable, Sendable {
  var name: String
  var size: Int64
  let loader: VideoLoader

  static func == (first: Self, second: Self) -> Bool { first.loader === second.loader }

  static func type(of name: String) -> UTType {
    UTType(filenameExtension: (name as NSString).pathExtension.lowercased()) ?? .mpeg4Movie
  }

  /// Known by name, because text files share some endings with videos (.ts, .mts).
  static func isOfAnotherKind(_ name: String) -> Bool {
    [
      "3g2", "3gp", "asf", "avi", "divx", "f4v", "flv", "m2ts", "mkv", "mpeg", "mpg", "mxf", "ogm", "ogv", "rm",
      "rmvb", "vob", "webm", "wmv",
    ].contains((name as NSString).pathExtension.lowercased())
  }
}

/// A video that plays no longer although nobody closed it.
public struct VideoStop: Sendable {
  enum Reason: Sendable {
    case ended(VideoEnd)
    /// Its bytes could be had, but the system's player can't play them.
    case unplayable
  }

  var video: FileVideo
  var reason: Reason
}

extension FileContent {
  /// Asks for the first byte to learn which version of the file the playing begins with.
  static func video(_ path: String, _ info: RemoteFileStatResult, pieces: @escaping MacFiles.Pieces) async throws
    -> FileContent
  {
    guard info.size <= DeviceVideo.largestFile else { return .notShown(size: info.size, .videoTooLarge) }
    guard info.size > 0 else { return .notShown(size: 0, .brokenVideo) }
    do {
      let first = try await pieces(path, 0..<1, nil)
      guard first.offset == 0, first.size > 0 else { throw MacFilesProblem.olderKage }
      return .video(
        FileVideo(
          name: (path as NSString).lastPathComponent, size: first.size,
          loader: VideoLoader(path, size: first.size, version: first.version)))
    } catch let error as RemoteFileError where error.code == .tooLarge {
      guard let size = error.size, size > DeviceVideo.largestFile else { throw MacFilesProblem.olderKage }
      return .notShown(size: size, .videoTooLarge)
    } catch let error as RemoteFileError where error.code == .badRequest {
      return .notShown(size: info.size, .otherVideo)
    }
  }
}
