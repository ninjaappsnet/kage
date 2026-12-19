import Foundation
import Testing

@testable import supacode

struct SignedProgramsTests {
  private static let sleep = URL(filePath: "/bin/sleep")

  @Test func aProgramIsCopiedAndSignedOnlyOnce() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let programs = SignedPrograms(folder: folder)
    async let one = programs.copy(of: Self.sleep)
    async let two = programs.copy(of: Self.sleep)
    let (first, second) = try await (one, two)
    let later = try await SignedPrograms(folder: folder).copy(of: Self.sleep)
    #expect(first == second)
    #expect(first == later)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).count == 1)
  }

  @Test func aTestGetsALinkOfItsOwnAndLeavesTheCopyBehind() async throws {
    let folder = try Self.folder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let programs = SignedPrograms(folder: folder)
    let test = folder.appending(path: "test", directoryHint: .isDirectory)
    let link = try await programs.link(named: "claude", to: Self.sleep, in: test)
    let copy = try await programs.copy(of: Self.sleep)
    #expect(link.lastPathComponent == "claude")
    #expect(link.resolvingSymlinksInPath() == copy.resolvingSymlinksInPath())
    try FileManager.default.removeItem(at: test)
    #expect(FileManager.default.isExecutableFile(atPath: copy.path(percentEncoded: false)))
  }

  @Test(arguments: ["bin/" + "codesign", ".copy" + "Item("])
  func noOtherTestSignsOrCopiesPrograms(_ way: String) throws {
    let tests = URL(filePath: #filePath).deletingLastPathComponent()
    let files = try #require(FileManager.default.enumerator(at: tests, includingPropertiesForKeys: nil))
      .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    try #require(files.count > 100)
    let making = try files.filter { try String(contentsOf: $0, encoding: .utf8).contains(way) }
    #expect(
      making.map(\.lastPathComponent) == ["SignedPrograms.swift"],
      "run a copy from SignedPrograms: a program that is deleted while macOS checks it crashes syspolicyd")
  }

  private static func folder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kage-signed-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }
}
