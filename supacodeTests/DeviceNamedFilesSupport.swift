import Darwin
import Foundation
import Testing

@testable import supacode

/// A home, a project and an ordinary folder, and a conversation whose messages name things in them.
nonisolated struct NamedFilesSetup {
  let disk: NamedPlacesOnDisk
  let conversation: ConversationFixture
  let project: String
  let work: String

  init() throws {
    disk = try NamedPlacesOnDisk()
    conversation = try ConversationFixture()
    project = try disk.scratch.makeDirectory("home/project")
    work = try disk.scratch.makeDirectory("home/work")
  }

  func remove() { disk.scratch.remove() }

  var home: String { disk.home }

  func open(session: String = FakeClaude.first) throws -> ClaudeOpenConversation {
    ClaudeOpenConversation(session: session, file: try conversation.open())
  }

  func files(places: DeviceNamedPlaces? = nil) throws -> DeviceNamedFiles {
    DeviceNamedFiles(
      conversation: try open(),
      projects: DeviceGateFiles(
        projectRoots: [project], homes: [home], handler: RemoteFileRequestHandler(kageVersion: nil)),
      places: places ?? disk.places(), home: home)
  }

  func id() throws -> String { try chat().id }

  /// What the chat is sent of the whole conversation.
  func chat() throws -> (id: String, entries: [DeviceChatEntry]) {
    var follower = DeviceChatFollower(home: home)
    let place = ClaudeConversationPlace.session(FakeClaude.first, try conversation.open())
    guard case .send(.opened(var page)) = follower.turn(at: place) else { return ("", []) }
    let id = page.conversation
    var entries = page.entries
    while page.from > 0 {
      follower.receive(.older(conversation: id, before: page.from))
      guard case .send(.older(let older)) = follower.turn(at: place), older.from < page.from else { return ("", []) }
      (page, entries) = (older, older.entries + entries)
    }
    return (id, entries)
  }

  /// The entry of the last row, unless another row is asked for.
  func entry(row: Int? = nil, block: Int = 0) -> String {
    let rows = WholeConversation.rows(conversation.data)
    let index = row ?? rows.count - 1
    return rows.indices.contains(index) ? ClaudeConversation.entryID(rows[index].from, block) : "0.0"
  }

  func file(_ path: String, below: String? = nil, row: Int? = nil, block: Int = 0) throws -> DeviceNamedFile {
    DeviceNamedFile(conversation: try id(), entry: entry(row: row, block: block), path: path, below: below)
  }

  func says(_ text: String) throws { try conversation.append(ClaudeRow.says(text)) }

  /// Says the path as inline code, so a space in it is part of it.
  func names(_ path: String) throws { try says("`\(path)`") }

  func read(_ path: String, below: String? = nil) throws -> NamedAnswer {
    NamedAnswer(try files().answer(.read(id: 1, try file(path, below: below), maxBytes: 1 << 20)))
  }

  func list(_ path: String, below: String? = nil, showHidden: Bool = true) throws -> NamedAnswer {
    NamedAnswer(try files().answer(.list(id: 1, try file(path, below: below), showHidden: showHidden)))
  }

  func stat(_ path: String, below: String? = nil) throws -> NamedAnswer {
    NamedAnswer(try files().answer(.stat(id: 1, try file(path, below: below))))
  }
}

nonisolated struct NamedAnswer {
  var line: Data
  var isAllowed: Bool

  init(_ answer: DeviceGateFiles.Answer) {
    line = answer.line
    isAllowed = answer.isAllowed
  }

  init(line: Data) {
    self.line = line
    isAllowed = true
  }

  var error: RemoteFileError? { decoded(RemoteFileEmptyResult.self)?.error }
  var text: String? {
    decoded(RemoteFileReadResult.self)?.result.map { String(bytes: $0.data, encoding: .utf8) ?? "?" }
  }
  var kind: RemoteFileKind? { decoded(RemoteFileStatResult.self)?.result?.kind }
  var entries: [RemoteFileListResult.Entry]? { decoded(RemoteFileListResult.self)?.result?.entries }
  var names: [String]? { entries?.map(\.name).sorted() }
  var id: Int? { decoded(RemoteFileEmptyResult.self)?.id }

  var isRefused: Bool { !isAllowed && [.permission, .conflict].contains(error?.code) }

  private func decoded<Result: Codable & Sendable>(_ type: Result.Type) -> RemoteFileResponse<Result>? {
    try? RemoteFileWire.decode(RemoteFileResponse<Result>.self, from: line)
  }
}

extension DeviceGateHost {
  nonisolated static let namedCommand = "kage1 named \(session)"

  func named(_ device: PairedDevice, _ access: DeviceAccess = .view) throws -> DeviceGateStream {
    let cli = try #require(Bundle.main.resourceURL?.appending(path: "bin/supacode"))
    return try DeviceGateStream(
      cli, ["host", "gate", "--device", device.id.uuidString, "--access", access.rawValue],
      environment: processEnvironment(["SSH_ORIGINAL_COMMAND": Self.namedCommand]))
  }

  nonisolated func makeFile(_ name: String, _ contents: String) throws -> String {
    let url = root.appending(path: name)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(contents.utf8).write(to: url)
    return url.path(percentEncoded: false)
  }
}

nonisolated extension DeviceGateStream {
  var answers: [NamedAnswer] {
    let lines = bytes.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).dropLast()
    return lines.map { NamedAnswer(line: Data($0)) }
  }

  func answer(_ request: DeviceNamedFilesRequest) async throws -> NamedAnswer? {
    let count = answers.count
    try send(RemoteFileWire.encodeLine(request) + Data("\n".utf8))
    guard await waits(until: { answers.count > count }) else { return nil }
    return answers.last
  }

  func read(_ file: DeviceNamedFile) async throws -> NamedAnswer? {
    try await answer(.read(id: answers.count + 1, file, maxBytes: 1 << 20))
  }

  func list(_ file: DeviceNamedFile) async throws -> NamedAnswer? {
    try await answer(.list(id: answers.count + 1, file, showHidden: true))
  }
}

extension FakeClaude {
  /// The entry of a conversation's last row.
  func lastEntry(_ sessionID: String = FakeClaude.first) -> String {
    let data = FileManager.default.contents(atPath: conversation(sessionID).path(percentEncoded: false)) ?? Data()
    return ClaudeConversation.entryID(WholeConversation.rows(data).last?.from ?? 0, 0)
  }
}
