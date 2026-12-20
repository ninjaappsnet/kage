import Foundation

/// The conversation a tab's Claude is in now.
nonisolated struct ClaudeOpenConversation: Sendable {
  var session: String
  var file: ClaudeConversationFile?

  /// Compares with the id the chat gave out. Only the chat's own channel can tell whether its version still holds, so
  /// any version is taken: the message itself is read again anyway.
  func isNamed(_ id: String) -> Bool {
    guard let file else { return id == session }
    return ClaudeConversationKey(session: session, file: file.identity).version(in: id) != nil
  }

  /// Reads the message again, as the chat does.
  func names(of entry: String, home: String) -> [ClaudeNamedPath] {
    guard let file, let offset = ClaudeConversation.Place(entry)?.offset, let size = file.stamp?.size, offset < size
    else { return [] }
    let reader = ClaudeConversationReader(file: file, home: home)
    guard reader.isRowStart(offset), let row = reader.row(at: offset, size: size) else { return [] }
    return reader.entries(of: row.data, at: offset).entries.first { $0.id == entry }?.names ?? []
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

  static let noVideo = RemoteFileError(
    code: .badRequest, message: "Only MP4, MOV and M4V videos can be read in pieces.")

  func answer(_ request: DeviceNamedFilesRequest) -> DeviceGateFiles.Answer {
    do throws(RemoteFileError) {
      switch request.operation {
      case .hello: return Self.greeting(request.id)
      case .list:
        let (file, named) = try open(request)
        let entries = try file.list(showHidden: request.showHidden ?? false) { isAllowed($0, in: named) }
        return DeviceGateFiles.success(request.id, entries)
      case .stat: return DeviceGateFiles.success(request.id, try open(request).file.stat())
      case .read where request.offset != nil: return DeviceGateFiles.success(request.id, try piece(request))
      case .read:
        let file = try open(request).file
        let contents = try file.read(maxBytes: min(request.maxBytes ?? 0, DeviceGateFiles.largestFile))
        guard !isKey(file, contents.data) else { throw Self.closed }
        return DeviceGateFiles.success(request.id, contents)
      case .write, .watch, .gitStatus: throw DeviceGateFiles.notAllowed
      }
    } catch {
      let refusals = [Self.otherConversation, Self.notNamed, Self.closed, DeviceGateFiles.notAllowed]
      let isRefusal = refusals.contains(error) || (request.offset != nil && Self.refusesPieces(error))
      return DeviceGateFiles.Answer(
        line: RemoteFileRequestHandler.failure(request.id, error), isAllowed: !isRefusal)
    }
  }

  static func greeting(_ id: Int) -> DeviceGateFiles.Answer {
    DeviceGateFiles.success(id, RemoteFileRequestHandler(kageVersion: nil).hello())
  }

  /// The file is looked at before and after its bytes are read, so they are all of the version the answer says.
  private func piece(_ request: DeviceNamedFilesRequest) throws(RemoteFileError) -> DeviceVideoPiece {
    let file = try open(request).file
    let (version, info) = (try file.version().text, try file.stat())
    guard info.kind == .file, DeviceVideo.isNamedLikeOne(file.place) else { throw Self.noVideo }
    guard info.size <= DeviceVideo.largestFile else {
      throw .tooLarge(size: info.size, maxBytes: DeviceVideo.largestFile)
    }
    guard request.version ?? version == version else { throw .fileChanged }
    let (offset, largest) = (request.offset ?? 0, min(request.maxBytes ?? 0, DeviceVideoPiece.largest))
    guard largest > 0, (0..<info.size).contains(offset) else {
      throw RemoteFileError(code: .badRequest, message: "The file has nothing there.")
    }
    let data = try file.bytes(from: offset, count: Int(min(largest, info.size - offset)))
    guard !isKey(file, file.head(DeviceKeyFiles.headLength)) else { throw Self.closed }
    guard try file.version().text == version else { throw .fileChanged }
    return DeviceVideoPiece(data: data, offset: offset, size: info.size, version: version)
  }

  private static func refusesPieces(_ error: RemoteFileError) -> Bool {
    error == .fileChanged || [.badRequest, .tooLarge].contains(error.code)
  }

  /// Only what the message says decides here. Whether the place may be opened is another question.
  func named(by asked: DeviceNamedFile) throws(RemoteFileError) -> ClaudeNamedPath {
    guard conversation.isNamed(asked.conversation) else { throw Self.otherConversation }
    let names = conversation.names(of: asked.entry, home: home)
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
    guard !isKey(file, file.head(DeviceKeyFiles.headLength)) else { throw Self.closed }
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
