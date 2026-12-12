import Foundation
import Testing

@testable import supacode

nonisolated struct DeviceGateFilesTests {
  private struct Setup {
    let scratch: RemoteFileScratchDirectory
    let project: String
    let outside: String
    let files: DeviceGateFiles

    init(roots: ((String) -> [String])? = nil) throws {
      scratch = try RemoteFileScratchDirectory()
      project = try scratch.makeDirectory("home/project")
      try scratch.makeFile("home/project/readme.txt", contents: "inside")
      try scratch.makeFile("home/project-secrets/key.txt", contents: "sibling")
      outside = try scratch.makeFile("home/.ssh/id_test", contents: "PRIVATE")
      files = DeviceGateFiles(
        projectRoots: roots?(scratch.path) ?? [project], homes: [scratch.appending("home")],
        handler: RemoteFileRequestHandler(kageVersion: nil))
    }

    func read(_ path: String) throws -> RemoteFileResponse<RemoteFileReadResult> {
      try RemoteFileWire.decode(
        RemoteFileResponse<RemoteFileReadResult>.self,
        from: files.answer(.read(id: 1, path: path, maxBytes: 1024)).line)
    }

    func code(_ request: RemoteFileRequest) throws -> RemoteFileErrorCode? {
      try RemoteFileWire.decode(RemoteFileResponse<RemoteFileEmptyResult>.self, from: files.answer(request).line)
        .error?.code
    }
  }

  @Test func readsAndListsInsideAProject() throws {
    let setup = try Setup()
    defer { setup.scratch.remove() }
    #expect(try setup.read(setup.project + "/readme.txt").result?.data == Data("inside".utf8))
    let list = try RemoteFileWire.decode(
      RemoteFileResponse<RemoteFileListResult>.self,
      from: setup.files.answer(.list(id: 1, path: setup.project, showHidden: true)).line)
    #expect(list.result?.entries.map(\.name) == ["readme.txt"])
    #expect(try setup.code(.stat(id: 1, path: setup.project + "/readme.txt")) == nil)
  }

  @Test func nothingOutsideAProjectCanBeRead() throws {
    let setup = try Setup()
    defer { setup.scratch.remove() }
    let link = setup.project + "/link"
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: setup.outside)
    let folderLink = setup.project + "/folder"
    try FileManager.default.createSymbolicLink(atPath: folderLink, withDestinationPath: setup.scratch.path)
    let paths = [
      setup.outside, "/etc/passwd", link, folderLink, folderLink + "/home/.ssh/id_test",
      setup.project + "/../.ssh/id_test", setup.project + "-secrets/key.txt", setup.scratch.appending("home"), "/",
      "readme.txt", "", setup.project + "/./../../home/.ssh/id_test",
    ]
    for path in paths {
      #expect(try setup.code(.read(id: 1, path: path, maxBytes: 1024)) == .permission, "read \(path)")
      #expect(try setup.code(.list(id: 1, path: path, showHidden: true)) == .permission, "list \(path)")
      #expect(try setup.code(.stat(id: 1, path: path)) == .permission, "stat \(path)")
      #expect(!setup.files.answer(.read(id: 1, path: path, maxBytes: 1024)).isAllowed)
    }
  }

  @Test func aMissingFileOutsideLooksLikeAnyOther() throws {
    let setup = try Setup()
    defer { setup.scratch.remove() }
    let missing = setup.scratch.appending("home/.ssh/missing")
    #expect(
      try setup.read(missing).error?.message == setup.read(setup.outside).error?.message)
    #expect(try setup.read(missing).error != nil)
    #expect(try setup.code(.stat(id: 1, path: setup.project + "/missing")) == .notFound)
  }

  @Test func aListedLinkDoesNotDescribeWhatItPointsAtOutside() throws {
    let setup = try Setup()
    defer { setup.scratch.remove() }
    try FileManager.default.createSymbolicLink(
      atPath: setup.project + "/link", withDestinationPath: setup.outside)
    let list = try RemoteFileWire.decode(
      RemoteFileResponse<RemoteFileListResult>.self,
      from: setup.files.answer(.list(id: 1, path: setup.project, showHidden: true)).line)
    let entry = try #require(list.result?.entries.first { $0.name == "link" })
    #expect(entry.targetKind == nil)
    #expect(entry.size == 0)
    #expect(entry.mtime == 0)
  }

  @Test func nothingCanBeWritten() throws {
    let setup = try Setup()
    defer { setup.scratch.remove() }
    let path = setup.project + "/new.txt"
    #expect(try setup.code(.write(id: 1, path: path, data: Data("x".utf8), expectedMtime: nil)) == .permission)
    #expect(!FileManager.default.fileExists(atPath: path))
    let existing = setup.project + "/readme.txt"
    #expect(try setup.code(.write(id: 1, path: existing, data: Data("x".utf8), expectedMtime: nil)) == .permission)
    #expect(FileManager.default.contents(atPath: existing) == Data("inside".utf8))
    #expect(try setup.code(.gitStatus(id: 1, root: setup.project)) == .permission)
    #expect(try setup.code(.watch(id: 1, paths: [setup.project])) == .permission)
  }

  @Test func aProjectThatHoldsTheHomeFolderOpensNothing() throws {
    let setup = try Setup { [$0 + "/home", $0, "/", "/Users"] }
    defer { setup.scratch.remove() }
    #expect(try setup.code(.read(id: 1, path: setup.outside, maxBytes: 1024)) == .permission)
    #expect(try setup.code(.read(id: 1, path: "/etc/hosts", maxBytes: 4096)) == .permission)
  }

  @Test func aProjectReachedThroughALinkStillWorks() throws {
    let setup = try Setup { scratch in
      let link = scratch + "/home/linked"
      try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: scratch + "/home/project")
      return [link]
    }
    defer { setup.scratch.remove() }
    #expect(try setup.read(setup.project + "/readme.txt").result?.data == Data("inside".utf8))
    #expect(try setup.code(.read(id: 1, path: setup.outside, maxBytes: 1024)) == .permission)
  }

  @Test func aLargeFileIsRefusedWhateverTheDeviceAsksFor() throws {
    let setup = try Setup()
    defer { setup.scratch.remove() }
    let path = setup.project + "/big.bin"
    FileManager.default.createFile(atPath: path, contents: nil)
    let handle = try FileHandle(forWritingTo: URL(filePath: path))
    try handle.truncate(atOffset: UInt64(DeviceGateFiles.largestFile) + 1)
    try handle.close()
    #expect(try setup.code(.read(id: 1, path: path, maxBytes: .max)) == .tooLarge)
  }

  @MainActor
  @Test(.timeLimit(.minutes(2)))
  func theGateReadsOnlyInsideProjectsAndWritesNothing() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    let inside = host.root.appending(path: "project/inside.txt")
    try Data("INSIDE".utf8).write(to: inside)
    let outside = host.root.appending(path: "other/secret.txt")
    try FileManager.default.createDirectory(
      at: outside.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("SECRET".utf8).write(to: outside)
    let created = host.root.appending(path: "project/new.txt").path(percentEncoded: false)
    let requests = try [
      RemoteFileRequest.read(id: 1, path: inside.path(percentEncoded: false), maxBytes: 100),
      RemoteFileRequest.read(id: 2, path: outside.path(percentEncoded: false), maxBytes: 100),
      RemoteFileRequest.write(id: 3, path: created, data: Data("x".utf8), expectedMtime: nil),
    ].map { try RemoteFileWire.encodeLine($0) + Data("\n".utf8) }.reduce(Data(), +)
    let run = try await host.gate("kage1 files", as: device, .typing, input: requests)
    let lines = run.output.split(separator: "\n").map(String.init)
    #expect(lines.count == 3)
    #expect(lines.first?.contains(Data("INSIDE".utf8).base64EncodedString()) == true)
    #expect(!run.output.contains(Data("SECRET".utf8).base64EncodedString()))
    #expect(lines.dropFirst().allSatisfy { $0.contains("permission") })
    #expect(!FileManager.default.fileExists(atPath: created))
  }

  @MainActor
  @Test(.timeLimit(.minutes(2)))
  func theGateOpensNothingWhenAProjectIsTheHomeFolder() async throws {
    let host = try DeviceGateHost(projectFolder: "h")
    defer { host.shutdown() }
    let device = try host.addDevice()
    let secret = host.paths.home.appending(path: "secret.txt")
    try Data("HOME-SECRET".utf8).write(to: secret)
    let requests = try [
      RemoteFileRequest.read(id: 1, path: secret.path(percentEncoded: false), maxBytes: 100),
      RemoteFileRequest.stat(id: 2, path: host.paths.home.path(percentEncoded: false)),
    ].map { try RemoteFileWire.encodeLine($0) + Data("\n".utf8) }.reduce(Data(), +)
    let run = try await host.gate("kage1 files", as: device, .view, input: requests)
    let lines = run.output.split(separator: "\n").map(String.init)
    #expect(lines.count == 2)
    #expect(!run.output.contains(Data("HOME-SECRET".utf8).base64EncodedString()))
    #expect(lines.allSatisfy { $0.contains("permission") }, "\(lines)")
  }

  @MainActor
  @Test(.timeLimit(.minutes(2)))
  func theGateOpensNothingWhenAProjectIsTheAccountsHomeFolder() async throws {
    let accountHome = try #require(NSHomeDirectoryForUser(NSUserName()))
    let host = try DeviceGateHost(projectPath: accountHome)
    defer { host.shutdown() }
    let device = try host.addDevice()
    let request = try RemoteFileWire.encodeLine(RemoteFileRequest.stat(id: 1, path: accountHome)) + Data("\n".utf8)
    let run = try await host.gate("kage1 files", as: device, .view, input: request)
    #expect(run.output.contains("permission"), "\(run.output)")
  }
}
