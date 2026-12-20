import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct FileReadOnlyTests {
  private static let lookingOperations: Set<RemoteFileOperation> = [.hello, .list, .stat, .read]
  private static let looking = Set(lookingOperations.map { "files \($0.rawValue)" })

  @Test(.timeLimit(.minutes(3)))
  func overAWholeBrowsingRunTheGateReceivesOnlyHelloListStatAndReadAndNothingChanges() async throws {
    let paired = try await PairedPhone.pair("Read-only iPhone")
    let phone = BrowsingPhone(paired)
    let folder = try ProjectFolder(paired.bench)
    try folder.file("notes.txt", Data("text".utf8))
    try folder.file("sub/.env", Data("KEY=1".utf8))
    try folder.file("picture", try Picture.data(width: 20, height: 20, type: "public.png"))
    try folder.file("binary", Data([0, 1, 2, 3]))
    try folder.link("out", to: "/etc/hosts")
    let before = try Self.contents(of: folder)

    try await phone.browse(folder)
    for name in ["notes.txt", "picture", "binary"] {
      try await phone.open(name)
      try await phone.send(.refreshed)
      try await phone.back()
    }
    try await phone.send(.showsHiddenChanged(true))
    try await phone.open("sub")
    try await phone.open(".env")
    phone.store.send(.onScreenChanged(false))
    try await phone.becomes { $0.files?.open == nil }
    phone.store.send(.onScreenChanged(true))
    try await phone.becomes { $0.files?.open != nil }
    try await phone.settles()
    try await phone.send(.pathChanged([.init(path: folder.path("out"), name: "out", kind: .file)]))
    phone.store.send(.files(.dismiss))

    let gateLog = try paired.gateLog
    let channels = gateLog.filter { $0.action == "files" }
    #expect(channels.map(\.event) == ["action", "action"], "the run needs one channel per connection, none refused")
    #expect(Set(gateLog.compactMap(\.action)).isSubset(of: Self.looking.union(["snapshot", "files"])))
    let asked = gateLog.compactMap(\.action).filter { $0.hasPrefix("files ") }
    #expect(asked.first == "files hello")
    #expect(asked.count { $0 == "files hello" } == 2)
    #expect(Set(asked) == Self.looking)
    #expect(try Self.contents(of: folder) == before)
  }

  @Test
  func theFileClientOffersOnlyListStatAndReadAndCanAskForNothingElse() throws {
    #expect(Mirror(reflecting: ScriptedFiles.none).children.compactMap(\.label) == ["list", "stat", "read", "pieces"])
    let piece = MacFilesRequest.piece(file: "/a", bytes: 0..<5, version: nil)
    #expect(throws: RemoteFileError.self, "a project's file is read in pieces") { try piece.line(id: 3) }
    let named = DeviceNamedFile(conversation: "c", entry: "0.0", path: "/a")
    let line = try piece.line(id: 3, of: .named(session: "supa-a", named))
    #expect(try RemoteFileWire.decode(DeviceNamedFilesRequest.self, from: line.dropLast()).operation == .read)
    let requests: [MacFilesRequest] = [
      .hello, .list(folder: "/a", showsHidden: true), .stat(path: "/a"), .read(file: "/a", largest: 5),
    ]
    let sent = try requests.map { request -> RemoteFileOperation in
      switch request {
      case .hello, .list, .stat, .read, .piece:
        let line = try request.line(id: 3)
        #expect(line.last == UInt8(ascii: "\n"))
        return try RemoteFileWire.decode(RemoteFileRequest.self, from: line.dropLast()).operation
      }
    }
    #expect(sent == [.hello, .list, .stat, .read])
  }

  @Test
  func theWireTypesAreTheMacsOwnAndOnlyTheReadOnlyRequestUsesThem() throws {
    let project = try String(contentsOf: AppSources.project.appending(path: "Project.swift"), encoding: .utf8)
    #expect(project.contains("\"../supacode/RemoteFileProtocol/RemoteFileWire.swift\""))
    let sources = try AppSources.all()
    #expect(sources.count > 30 && sources["KageMobileApp.swift"] != nil)
    let declares = sources.filter { $0.value.contains(/(enum|struct|class|typealias) RemoteFile/) }
    #expect(declares.isEmpty, "\(declares.keys)")
    for onlyInTheRequest in ["RemoteFileRequest", "encodeLine"] {
      let uses = sources.mapValues { $0.ranges(of: onlyInTheRequest).count }.filter { $0.value > 0 }
      #expect(uses == ["MacFiles.swift": 1], "\(onlyInTheRequest)")
    }
    let changing = RemoteFileOperation.allCases.filter { !Self.lookingOperations.contains($0) }
    #expect(changing.contains(.write))
    let asks =
      changing.map { #"\.\#($0.rawValue)\s*\(\s*id\s*:"# } + [#"\boperation\b"#, "RemoteFileOperation", #"\\*"op\\*""#]
    for ask in asks {
      let pattern = try Regex(ask)
      let found = sources.filter { $0.value.contains(pattern) }
      #expect(found.isEmpty, "\(ask) in \(found.keys)")
    }
    let channels = sources.filter { $0.value.contains("DeviceGateRequest.files") }
    #expect(Set(channels.keys).isSubset(of: ["MacFiles.swift", "MacFilesChannel.swift"]), "\(channels.keys)")
  }

  private static func contents(of folder: ProjectFolder) throws -> [String: Data?] {
    try FileManager.default.subpathsOfDirectory(atPath: folder.path).reduce(into: [:]) {
      $0[$1] = FileManager.default.contents(atPath: folder.path($1))
    }
  }
}
