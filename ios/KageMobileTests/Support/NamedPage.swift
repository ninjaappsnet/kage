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

  var path: String { self == .video ? "/tmp/clip.mp4" : "/tmp/notes.txt" }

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
    if self == .video { files.serve(ServedVideo(try await TestVideo(seconds: 5).data())) }
    try #require(await app.window.becomes { !files.asks.isEmpty })
    switch try says() {
    case .nothing: if self == .notConnected { app.mac.end() }
    case .failure: files.answer(0, .failure(RemoteFileError(code: .notFound, message: "No such file")))
    case .file(let size, let contents):
      if self != .video {
        files.answer(0, .success(.info(RemoteFileStatResult(kind: .file, size: Int64(size), mtime: 0))))
      }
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
    case .loading, .notConnected: .nothing
    case .failed: .failure
    case .emptyFile: .file(size: 0, Data())
    case .emptyFolder: .folder([])
    case .notShown: .file(size: 21 << 20, nil)
    case .folder:
      .folder((1...30).map { RemoteFileListResult.Entry(name: "note \($0).txt", kind: .file, size: 5, mtime: 0) })
    case .text: .file(size: 5, Data("notes".utf8))
    case .picture:
      .file(size: 5, try Picture.data(width: 300, height: 200, type: "public.png"))
    case .video: .file(size: 5, nil)
    }
  }

  /// Nil where the page has no words of its own.
  private var sign: String? {
    switch self {
    case .loading: "Loading…"
    case .failed: "Try Again"
    case .notConnected, .video: nil
    case .emptyFile: "Empty File"
    case .emptyFolder: "Empty Folder"
    case .notShown: "Files over 20 MB can't be shown."
    case .folder: "note 1.txt"
    case .text: "notes"
    case .picture: "300 by 200 pixels"
    }
  }
}
