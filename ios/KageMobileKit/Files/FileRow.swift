import Foundation

/// One entry of a listed folder.
struct FileRow: Equatable, Identifiable, Sendable {
  var name: String
  var isFolder: Bool
  var isLink: Bool
  var size: Int64?
  var place: FilesFeature.Place?

  var id: String { name }

  init(_ entry: RemoteFileListResult.Entry, in folder: String) {
    let kind = entry.kind == .symlink ? entry.targetKind : entry.kind
    name = entry.name
    isFolder = kind == .dir
    isLink = entry.kind == .symlink
    size = kind == .file ? entry.size : nil
    place = kind.map {
      FilesFeature.Place(
        path: (folder.hasSuffix("/") ? folder : folder + "/") + entry.name, name: entry.name,
        kind: $0 == .dir ? .folder : .file)
    }
  }

  static func rows(_ entries: [RemoteFileListResult.Entry], in folder: String) -> [FileRow] {
    entries.map { FileRow($0, in: folder) }.sorted { first, second in
      if first.isFolder != second.isFolder { return first.isFolder }
      return first.name.localizedStandardCompare(second.name) == .orderedAscending
    }
  }
}

extension String {
  var fileNameOnOneLine: String {
    String(
      String.UnicodeScalarView(
        unicodeScalars.map { scalar in
          switch scalar.value {
          case 0..<0x20: Unicode.Scalar(0x2400 + scalar.value) ?? scalar
          case 0x7F: "\u{2421}"
          default: scalar
          }
        }))
  }
}
