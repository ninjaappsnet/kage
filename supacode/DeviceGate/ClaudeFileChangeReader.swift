import Foundation

/// Works out what the call in a message of Claude Code's permission hook would change, or says why it can't.
nonisolated struct ClaudeFileChangeReader: Sendable {
  typealias Silence = ClaudeFileChange.Silence

  /// The folder of the tab as Kage knows it. The folder in Claude's message decides nothing.
  var project: String
  var calls = MacGuardedPlaces.Calls.live

  func change(of message: Data) -> Result<ClaudeFileChange, Silence> {
    do throws(Silence) {
      return .success(try Self.change(from: try read(message)))
    } catch {
      return .failure(error)
    }
  }

  /// A call of Claude and the file it is about, before anything is worked out from them.
  struct Reading {
    fileprivate var call: ClaudeFileCall
    var found: Found
    /// As the message names it, which is where Claude writes.
    var path: String { call.path }
  }

  func read(_ message: Data) throws(Silence) -> Reading {
    let call = try ClaudeFileCall(message)
    return Reading(call: call, found: try find(call.path))
  }

  static func change(from reading: Reading) throws(Silence) -> ClaudeFileChange {
    let (call, found) = (reading.call, reading.found)
    let new = try call.newText(over: found.text)
    guard !DeviceKeyFiles.startsLikeOne(Data(new)) else { throw .keyFile }
    guard new.count <= ClaudeFileChange.largestFile else { throw .tooLarge }
    try checkPlain(new)
    guard new != found.text else { throw .nothingChanges }
    return try ClaudeFileChange(place: found.place, old: found.text, new: new, places: call.places(in: found.text))
  }

  struct Found {
    var place: String
    /// Nil where there is no file yet.
    var text: [UInt8]?
  }

  /// Asks every guard and reads the file, and works nothing out.
  func find(_ path: String) throws(Silence) -> Found {
    guard project.utf8.first == UInt8(ascii: "/") else { throw .outsideTheProject }
    let guarded = MacGuardedPlaces(calls: calls)
    guard let guarded, let walked = guarded.place(of: project) else { throw .guardedPlace }
    let files = DeviceGateFiles(
      projectRoots: [walked], homes: [guarded.home], handler: RemoteFileRequestHandler(kageVersion: nil),
      links: .refused)
    guard let root = DeviceOpenFile.realPlace(walked, links: .refused), files.isInsideProject(root),
      let below = Self.below([project, root], path)
    else { throw .outsideTheProject }
    let names = Self.names(in: below)
    guard let name = names.last, !names.contains(where: { ["", ".", ".."].contains($0) }) else { throw .otherSpelling }
    guard !names.contains(where: { $0.utf8.first == UInt8(ascii: ".") }) else { throw .hiddenName }
    let place = ([root] + names).joined(separator: "/")
    guard !DeviceKeyFiles.isNamedLikeOne(place) else { throw .keyFile }
    try Self.checkWalk(place, in: guarded, otherwise: .link)
    let folder = try Self.folder(([root] + names.dropLast()).joined(separator: "/"), in: guarded)
    let file: DeviceOpenFile
    do {
      file = try DeviceOpenFile(name, in: folder, links: .refused)
    } catch {
      try Self.checkWalk(place, in: guarded, otherwise: .guardedPlace)
      guard error.code == .notFound else { throw .unreadable }
      return Found(place: place, text: nil)
    }
    guard (try? file.isFileOrFolder()) == true, (try? file.stat())?.kind == .file else { throw .notAFile }
    guard (try? file.hasSecondName()) == false else { throw .secondName }
    try Self.check(file.place, is: place)
    guard files.isInsideProject(file.place) else { throw .outsideTheProject }
    return Found(place: file.place, text: try Self.text(of: file))
  }

  private static func below(_ roots: [String], _ path: String) -> Substring? {
    for root in roots where DeviceOpenFile.contains(path, in: root) && path.utf8.count > root.utf8.count + 1 {
      return Substring(path.utf8.dropFirst(root.utf8.count + 1))
    }
    return nil
  }

  /// Splits on bytes, as the disk does: a slash and a combining accent behind it are one Character.
  private static func names(in path: Substring) -> [String] {
    path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).map { String(Substring($0)) }
  }

  private static func checkWalk(
    _ place: String, in guarded: MacGuardedPlaces, otherwise problem: Silence
  ) throws(Silence) {
    guard let walked = guarded.place(of: place) else { throw .guardedPlace }
    guard walked.utf8.elementsEqual(place.utf8) else { throw problem }
  }

  private static func folder(_ path: String, in guarded: MacGuardedPlaces) throws(Silence) -> DeviceOpenFile {
    let folder: DeviceOpenFile
    do {
      folder = try DeviceOpenFile(path, links: .refused)
    } catch {
      try checkWalk(path, in: guarded, otherwise: .guardedPlace)
      throw error.code == .notFound ? .noFolder : .unreadable
    }
    try check(folder.place, is: path)
    guard (try? folder.stat())?.kind == .dir else { throw .noFolder }
    return folder
  }

  private static func check(_ place: String, is path: String) throws(Silence) {
    guard !place.utf8.elementsEqual(path.utf8) else { return }
    throw DevicePlace(place)?.folded == DevicePlace(path)?.folded ? .otherSpelling : .link
  }

  private static func text(of file: DeviceOpenFile) throws(Silence) -> [UInt8] {
    let read: RemoteFileReadResult
    do {
      read = try file.read(maxBytes: Int64(ClaudeFileChange.largestFile))
    } catch {
      let head = file.head(DeviceKeyFiles.headLength)
      guard error.code == .tooLarge, !head.isEmpty else { throw .unreadable }
      throw DeviceKeyFiles.startsLikeOne(head) ? .keyFile : .tooLarge
    }
    guard !DeviceKeyFiles.startsLikeOne(read.data) else { throw .keyFile }
    let text = [UInt8](read.data)
    try checkPlain(text)
    return text
  }

  private static func checkPlain(_ text: [UInt8]) throws(Silence) {
    let hasNulOrCarriageReturn = text.contains { $0 == 0 || $0 == UInt8(ascii: "\r") }
    guard !hasNulOrCarriageReturn, !text.starts(with: [0xEF, 0xBB, 0xBF]),
      String(validating: text, as: UTF8.self) != nil
    else { throw .notPlainText }
  }
}

private nonisolated struct Name: CodingKey {
  var stringValue: String
  var intValue: Int? { nil }

  init(stringValue: String) { self.stringValue = stringValue }
  init?(intValue: Int) { nil }
}

/// Read with JSONDecoder: JSONSerialization drops a byte order mark at the start of a text and takes 1 for true.
private nonisolated struct Message: Decodable {
  struct Input: Decodable {
    var fields: KeyedDecodingContainer<Name>

    init(from decoder: any Decoder) throws { fields = try decoder.container(keyedBy: Name.self) }

    func has(only names: Set<String>) -> Bool { names.isSuperset(of: fields.allKeys.map(\.stringValue)) }

    func text(_ name: String) -> String? { try? fields.decode(String.self, forKey: Name(stringValue: name)) }

    func yesOrNo(_ name: String) -> Bool? {
      let name = Name(stringValue: name)
      return fields.contains(name) ? try? fields.decode(Bool.self, forKey: name) : false
    }
  }

  var tool: String
  var mode: String?
  var isOfAHelper: Bool
  var input: Input

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: Name.self)
    tool = try values.decode(String.self, forKey: Name(stringValue: "tool_name"))
    mode = try? values.decode(String.self, forKey: Name(stringValue: "permission_mode"))
    isOfAHelper = values.contains(Name(stringValue: "agent_id"))
    input = try values.decode(Input.self, forKey: Name(stringValue: "tool_input"))
  }
}

/// The call of a message, as Claude Code hands it to a hook.
private nonisolated struct ClaudeFileCall {
  enum Tool {
    case edit(old: [UInt8], new: [UInt8], isEverywhere: Bool)
    case whole([UInt8])
  }

  var path: String
  var tool: Tool

  init(_ message: Data) throws(ClaudeFileChange.Silence) {
    guard let message = try? JSONDecoder().decode(Message.self, from: message) else { throw .unknownMessage }
    guard message.mode == "default" else { throw .notTheDefaultMode }
    guard !message.isOfAHelper else { throw .helper }
    let input = message.input
    switch message.tool {
    case "Edit":
      guard input.has(only: ["file_path", "old_string", "new_string", "replace_all"]),
        let path = input.text("file_path"), let old = input.text("old_string"), let new = input.text("new_string"),
        let isEverywhere = input.yesOrNo("replace_all")
      else { throw .unknownField }
      self.path = path
      tool = .edit(old: [UInt8](old.utf8), new: [UInt8](new.utf8), isEverywhere: isEverywhere)
    case "Write":
      guard input.has(only: ["file_path", "content"]), let path = input.text("file_path"),
        let content = input.text("content")
      else { throw .unknownField }
      self.path = path
      tool = .whole([UInt8](content.utf8))
    default: throw .otherTool
    }
  }

  func newText(over text: [UInt8]?) throws(ClaudeFileChange.Silence) -> [UInt8] {
    switch tool {
    case .whole(let content): return content
    case .edit(let old, let new, let isEverywhere):
      guard !old.isEmpty else { throw .oldTextEmpty }
      guard let text else { throw .noFile }
      let places = Self.places(of: old, in: text)
      guard !places.isEmpty else { throw .oldTextMissing }
      guard isEverywhere || places.count == 1, zip(places, places.dropFirst()).allSatisfy({ $1 - $0 >= old.count })
      else { throw .oldTextRepeated }
      let lineEnd = UInt8(ascii: "\n")
      let leavesALineEnd = places.contains { $0 + old.count < text.count && text[$0 + old.count] == lineEnd }
      guard !new.isEmpty || old.last == lineEnd || !leavesALineEnd else { throw .leavesTheLineEnd }
      guard text.count + places.count * (new.count - old.count) <= ClaudeFileChange.largestFile else {
        let head = Self.replaced(places, old.count, new, in: text, atLeast: DeviceKeyFiles.headLength)
        throw DeviceKeyFiles.startsLikeOne(Data(head)) ? .keyFile : .tooLarge
      }
      return Self.replaced(places, old.count, new, in: text)
    }
  }

  /// Nil for a Write.
  func places(in text: [UInt8]?) -> Int? {
    guard case .edit(let old, _, _) = tool, let text else { return nil }
    return Self.places(of: old, in: text).count
  }

  /// The new text, or its beginning once that has the length.
  private static func replaced(
    _ places: [Int], _ length: Int, _ new: [UInt8], in text: [UInt8], atLeast enough: Int = .max
  ) -> [UInt8] {
    var result: [UInt8] = []
    var next = 0
    for place in places {
      guard result.count < enough else { return result }
      result += text[next..<place]
      result += new
      next = place + length
    }
    return result + text[next...]
  }

  /// Also those that overlap, in one pass (Knuth, Morris, Pratt).
  private static func places(of part: [UInt8], in text: [UInt8]) -> [Int] {
    var fallbacks = [0]
    var matched = 0
    for byte in part.dropFirst() {
      while matched > 0, part[matched] != byte { matched = fallbacks[matched - 1] }
      if part[matched] == byte { matched += 1 }
      fallbacks.append(matched)
    }
    var places: [Int] = []
    matched = 0
    for (index, byte) in text.enumerated() {
      while matched > 0, matched == part.count || part[matched] != byte { matched = fallbacks[matched - 1] }
      if part[matched] == byte { matched += 1 }
      if matched == part.count { places.append(index + 1 - matched) }
    }
    return places
  }
}
