import Foundation

/// The conversation a tab's Claude is in now.
nonisolated struct ClaudeOpenConversation: Sendable {
  var session: String
  var file: ClaudeConversationFile?

  /// Compares with the id the chat gave out. The chat ends it with how often it saw the file rewritten, which only
  /// that one channel knows, so any such number is taken: the message itself is read again anyway.
  func isNamed(_ id: String) -> Bool {
    guard let file else { return id.utf8.elementsEqual(session.utf8) }
    let own = "\(session):\(file.identity.inode):\(file.identity.born)"
    if id.utf8.elementsEqual(own.utf8) { return true }
    guard id.utf8.starts(with: (own + ":").utf8) else { return false }
    let rewrites = String(id.dropFirst(own.count + 1))
    return Int(rewrites).map { $0 > 0 && String($0) == rewrites } ?? false
  }

  func row(of entry: String) -> ClaudeConversation.Found? {
    guard let file, let place = ClaudeConversation.Place(entry), let size = file.stamp?.size, place.offset < size
    else { return nil }
    let reader = ClaudeConversationReader(file: file)
    guard reader.isRowStart(place.offset), let data = reader.row(at: place.offset, size: size)?.data else { return nil }
    return ClaudeConversation.Found(row: data, place: place)
  }
}

/// Opens what a message of a conversation names, and what lies below a folder it names. Never writes.
nonisolated struct DeviceNamedFiles: Sendable {
  var conversation: ClaudeOpenConversation
  var projects: DeviceGateFiles
  var places: DeviceNamedPlaces
  var home: String

  static let otherConversation = RemoteFileError(code: .conflict, message: "This tab has another conversation now.")
  static let notNamed = RemoteFileError(code: .permission, message: "Claude doesn't name that in this message.")
  static let closed = RemoteFileError(code: .permission, message: "Kage keeps this place closed to paired devices.")

  func answer(_ request: DeviceNamedFilesRequest) -> DeviceGateFiles.Answer {
    do throws(RemoteFileError) {
      switch request.operation {
      case .hello: return Self.greeting(request.id)
      case .list:
        let (file, named) = try open(request)
        let entries = try file.list(showHidden: request.showHidden ?? false) { isAllowed($0, in: named) }
        return DeviceGateFiles.success(request.id, entries)
      case .stat:
        let file = try open(request).file
        guard !isKey(file, file.head(DeviceKeyFiles.headLength)) else { throw Self.closed }
        return DeviceGateFiles.success(request.id, try file.stat())
      case .read:
        let file = try open(request).file
        let contents = try file.read(maxBytes: min(request.maxBytes ?? 0, DeviceGateFiles.largestFile))
        guard !isKey(file, contents.data) else { throw Self.closed }
        return DeviceGateFiles.success(request.id, contents)
      case .write, .watch, .gitStatus: throw DeviceGateFiles.notAllowed
      }
    } catch {
      let refusals = [Self.otherConversation, Self.notNamed, Self.closed, DeviceGateFiles.notAllowed]
      return DeviceGateFiles.Answer(
        line: RemoteFileRequestHandler.failure(request.id, error), isAllowed: !refusals.contains(error))
    }
  }

  static func greeting(_ id: Int) -> DeviceGateFiles.Answer {
    DeviceGateFiles.success(id, RemoteFileRequestHandler(kageVersion: nil).hello())
  }

  /// Only what the message says decides here. Whether the place may be opened is another question.
  func named(by asked: DeviceNamedFile) throws(RemoteFileError) -> ClaudeNamedPath {
    guard conversation.isNamed(asked.conversation) else { throw Self.otherConversation }
    let names = conversation.row(of: asked.entry).map { ClaudeConversation.names(of: $0, home: home) } ?? []
    guard let name = names.first(where: { $0.path.utf8.elementsEqual(asked.path.utf8) }) else { throw Self.notNamed }
    return name
  }

  private func open(
    _ request: DeviceNamedFilesRequest
  ) throws(RemoteFileError) -> (file: DeviceOpenFile, named: DeviceOpenFile) {
    guard let asked = request.file else { throw Self.notNamed }
    let named = try open(named(by: asked).path, in: nil)
    guard let below = asked.below else { return (named, named) }
    guard Self.isPlain(below) else { throw Self.closed }
    return (try open(below, in: named), named)
  }

  private func open(_ path: String, in folder: DeviceOpenFile?) throws(RemoteFileError) -> DeviceOpenFile {
    let file: DeviceOpenFile
    do {
      file = try DeviceOpenFile(path, in: folder)
    } catch {
      let place = DeviceOpenFile.wouldBePlace(folder.map { $0.place + "/" + path } ?? path)
      guard !DeviceOpenFile.isLink(path, in: folder), isAllowed(place, in: folder) else { throw Self.closed }
      throw error
    }
    guard isAllowed(file.place, in: folder) else { throw Self.closed }
    guard try file.isFileOrFolder() else {
      throw RemoteFileError(code: .badRequest, message: "Not a file: \(file.place)")
    }
    return file
  }

  private func isAllowed(_ place: String, in folder: DeviceOpenFile?) -> Bool {
    if let folder, !DeviceOpenFile.contains(place, in: folder.place) { return false }
    if projects.isInsideProject(place) { return true }
    return places.isOpen(place) && !DeviceKeyFiles.isNamedLikeOne(place)
  }

  private func isKey(_ file: DeviceOpenFile, _ contents: Data) -> Bool {
    !projects.isInsideProject(file.place) && DeviceKeyFiles.startsLikeOne(contents)
  }

  private static func isPlain(_ below: String) -> Bool {
    let names = below.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
    return below.utf8.count <= ClaudeConversation.longestNamedPath && !below.utf8.contains(0)
      && !names.contains { $0.isEmpty || $0.elementsEqual(".".utf8) || $0.elementsEqual("..".utf8) }
  }
}
