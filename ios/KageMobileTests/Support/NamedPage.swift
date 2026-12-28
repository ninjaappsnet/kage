import Foundation
import Testing

@testable import KageMobileKit

/// What the page of a file Claude named can hold.
nonisolated enum NamedPage: CaseIterable {
  case loading
  case failed
  case notConnected
  case emptyFile
  case emptyFolder
  case notShown
  case folder
  case text
  case picture
  case video
  case markdown
  /// Drawn as its source, and a line of the app's own says why.
  case longMarkdown
  /// Its player waits for bytes that don't come.
  case videoThatLoads

  /// What stays on the page when the connection is lost or a refresh fails.
  static let withContents: [Self] = [
    .emptyFile, .emptyFolder, .notShown, .folder, .text, .picture, .video, .markdown, .longMarkdown,
  ]

  var isVideo: Bool { self == .video || self == .videoThatLoads }

  var path: String {
    switch self {
    case .video, .videoThatLoads: "/tmp/clip.mp4"
    case .markdown, .longMarkdown: "/tmp/notes.md"
    default: "/tmp/notes.txt"
    }
  }

  private enum MacSays {
    case nothing
    case failure
    case file(size: Int, Data?)
    case folder([RemoteFileListResult.Entry])
  }

  /// The Mac answers what the app asked for the page, and the page says it.
  @MainActor
  func comes(from app: AppWithMac, to reader: AccessibilityClient) async throws {
    let files = app.mac.namedFiles
    try #require(await app.window.becomes { !files.asks.isEmpty })
    if isVideo {
      let video = ServedVideo(try await TestVideo(seconds: 5).data())
      if self == .video { files.serve(video) }
      files.answer(0, .success(try video.answer(files.asks[0])))
      if self == .videoThatLoads {
        try #require(await app.window.becomes { files.asks.count == 2 })
        files.answer(1, .success(try video.answer(files.asks[1])))
      }
    }
    switch try says() {
    case .nothing: if self == .notConnected { app.mac.end() }
    case .failure: files.answer(0, .failure(RemoteFileError(code: .notFound, message: "No such file")))
    case .file(let size, let contents):
      files.answer(0, .success(.info(RemoteFileStatResult(kind: .file, size: Int64(size), mtime: 0))))
      if let contents {
        try #require(await app.window.becomes { files.asks.count == 2 })
        files.answer(1, .success(.contents(contents)))
      }
    case .folder(let entries):
      files.answer(0, .success(.info(RemoteFileStatResult(kind: .dir, size: 0, mtime: 0))))
      try #require(await app.window.becomes { files.asks.count == 2 })
      files.answer(1, .success(.entries(entries)))
    }
    if let sign {
      try #require(await reader.finds { $0.contains(sign) } != nil, "\(self): \(reader.labels)")
    }
  }

  private func says() throws -> MacSays {
    switch self {
    case .loading, .notConnected, .video, .videoThatLoads: .nothing
    case .failed: .failure
    case .emptyFile: .file(size: 0, Data())
    case .emptyFolder: .folder([])
    case .notShown: .file(size: 21 << 20, nil)
    case .folder:
      .folder((1...30).map { RemoteFileListResult.Entry(name: "note \($0).txt", kind: .file, size: 5, mtime: 0) })
    case .text: .file(size: 5, Data("notes".utf8))
    case .picture:
      .file(size: 5, try Picture.data(width: 300, height: 200, type: "public.png"))
    case .markdown: .file(size: 5, Data("# Notes\n\nnotes".utf8))
    case .longMarkdown: .file(size: 5, Data(String(repeating: "notes ", count: 6_000).utf8))
    }
  }

  /// Nil where the page has no words of its own.
  private var sign: String? {
    switch self {
    case .loading: "Loading…"
    case .failed: "Try Again"
    case .notConnected: nil
    case .video: "Video"
    case .markdown: "Notes"
    case .longMarkdown: "Too long to be formatted."
    case .videoThatLoads: "Loading video"
    case .emptyFile: "Empty File"
    case .emptyFolder: "Empty Folder"
    case .notShown: "Files over 20 MB can't be shown."
    case .folder: "note 1.txt"
    case .text: "notes"
    case .picture: "300 by 200 pixels"
    }
  }
}
