import Foundation
import UniformTypeIdentifiers

/// A file or folder a message of Claude names, as the row below the message shows it.
struct ChatFile: Hashable, Identifiable, Sendable {
  /// What Claude wrote.
  var text: String
  /// Where it is on the Mac.
  var path: String

  static func named(by entry: DeviceChatEntry) -> [ChatFile] {
    (entry.names ?? []).map { ChatFile(text: $0.text, path: $0.path) }
  }

  var id: String { path }

  var name: String { (path as NSString).lastPathComponent.fileNameOnOneLine }

  /// The folder as Claude wrote it when that says where it is, else the name of the one the file is in.
  var folder: String {
    let written = (text as NSString).deletingLastPathComponent
    let isClear = !written.isEmpty && !written.hasPrefix(".") && !text.contains("://")
    let folder = isClear ? written : ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
    return folder.fileNameOnOneLine
  }

  var symbol: String {
    if text.hasSuffix("/") { return "folder" }
    if FileMarkdown.isNamedLikeOne(path) { return "doc.richtext" }
    let type = UTType(filenameExtension: (path as NSString).pathExtension)
    if type?.conforms(to: .image) == true { return "photo" }
    return type?.conforms(to: .text) == true ? "doc.text" : "doc"
  }
}
