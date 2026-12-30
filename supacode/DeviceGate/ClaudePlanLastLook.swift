import Foundation

/// Whether the file of a plan holds the text on its card. Claude Code reads that file again after an approval.
nonisolated struct ClaudePlanLastLook: Sendable {
  let path: String
  let text: String
  var calls = MacGuardedPlaces.Calls.live

  /// Opens nothing where macOS would ask the person, and follows no link to the file itself.
  func isAsShown() -> Bool {
    let names = DevicePlace.names(in: path)
    guard path.utf8.first == UInt8(ascii: "/"), let name = names.last, ![".", ".."].contains(name),
      let folder = MacGuardedPlaces(calls: calls)?.place(of: "/" + names.dropLast().joined(separator: "/")),
      let open = try? DeviceOpenFile(folder, links: .refused), open.place.utf8.elementsEqual(folder.utf8),
      let file = try? DeviceOpenFile(name, in: open, links: .refused), (try? file.stat())?.kind == .file,
      let read = try? file.read(maxBytes: Int64(text.utf8.count))
    else { return false }
    return read.data.elementsEqual(text.utf8)
  }
}
