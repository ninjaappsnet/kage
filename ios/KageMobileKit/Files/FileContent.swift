import Foundation

/// What the viewer shows for one file.
enum FileContent: Equatable, Sendable {
  enum Reason: Equatable, Sendable {
    case tooLarge
    case tooLongText
    case tooManyPixels(width: Int, height: Int)
    case neitherTextNorImage
    case videoTooLarge
    case otherVideo
    case brokenVideo
  }

  case text(FileText)
  case image(FileImage)
  case video(FileVideo)
  case notShown(size: Int64, Reason)

  static let largestText: Int64 = 2 << 20
  static let largestImage: Int64 = 20 << 20

  init(_ data: Data) {
    let size = Int64(data.count)
    if let text = FileText.decode(data) {
      self = size <= Self.largestText ? .text(FileText(text)) : .notShown(size: size, .tooLongText)
      return
    }
    self =
      switch FileImage.decode(data) {
      case .image(let image): .image(image)
      case .tooManyPixels(let width, let height): .notShown(size: size, .tooManyPixels(width: width, height: height))
      case .notAnImage: .notShown(size: size, .neitherTextNorImage)
      }
  }

  static func load(_ path: String, from files: MacFiles) async throws -> FileContent {
    try await load(path, try await files.stat(path), from: files)
  }

  static func load(_ path: String, _ info: RemoteFileStatResult, from files: MacFiles) async throws -> FileContent {
    guard info.kind == .file else { throw RemoteFileError(code: .badRequest, message: "Not a file.") }
    if let pieces = files.pieces {
      if DeviceVideo.isNamedLikeOne(path) { return try await video(path, info, pieces: pieces) }
      if FileVideo.isOfAnotherKind(path) { return .notShown(size: info.size, .otherVideo) }
    }
    var size = info.size
    while let largest = largestRead(for: size) {
      do {
        return FileContent(try await files.read(path, largest).data)
      } catch let error as RemoteFileError where error.code == .tooLarge {
        guard let grown = error.size, grown > largest else { throw error }
        size = grown
      }
    }
    return .notShown(size: size, .tooLarge)
  }

  private static func largestRead(for size: Int64) -> Int64? {
    if size <= largestText { return largestText }
    return size <= largestImage ? largestImage : nil
  }
}

extension FileContent.Reason {
  static func title(size: Int64) -> String { size.formatted(.byteCount(style: .file)) }

  var message: String {
    switch self {
    case .tooLarge: "Files over 20 MB can't be shown."
    case .tooLongText: "Text over 2 MB can't be shown."
    case .tooManyPixels(let width, let height): "An image of \(width) × \(height) pixels can't be shown."
    case .neitherTextNorImage: "Only text and images can be shown."
    case .videoTooLarge: "Videos over 500 MB can't be played."
    case .otherVideo: "Only MP4, MOV and M4V videos can be played."
    case .brokenVideo: "This video is damaged or of a kind iOS can't play."
    }
  }
}
