import Foundation
import Testing

@testable import supacode

/// The scan / delete script, run for real against temporary git repositories
/// with this Mac's `/bin/sh` (the same script runs on a remote host over ssh).
/// Nonisolated: waiting on processes must not block the main actor.
nonisolated struct DevCleanupScriptTests {
  private struct GitFailure: Error {
    let message: String
  }

  private struct Fixture {
    let base: URL
    let home: URL
    let repo: URL

    func worktree(_ name: String) -> URL { base.appending(path: name) }
  }

  @discardableResult
  private static func git(_ arguments: [String], in directory: URL, date: String? = nil) async throws -> String {
    var environment = [
      "GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@example.com",
      "GIT_COMMITTER_NAME": "T", "GIT_COMMITTER_EMAIL": "t@example.com",
      "PATH": "/usr/bin:/bin", "HOME": directory.path,
    ]
    if let date {
      environment["GIT_AUTHOR_DATE"] = date
      environment["GIT_COMMITTER_DATE"] = date
    }
    let result = try await RemotePasteProcess.run(
      executableURL: URL(filePath: "/usr/bin/env"),
      arguments: environment.map { "\($0.key)=\($0.value)" } + ["/usr/bin/git", "-C", directory.path] + arguments,
      input: Data()
    )
    let output = String(bytes: result.stdout + result.stderr, encoding: .utf8) ?? ""
    guard result.status == 0 else { throw GitFailure(message: "git \(arguments): \(output)") }
    return output
  }

  private static func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
  }

  private static func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  /// A repo whose main branch has one commit, plus worktrees:
  /// - `merged`: committed after it was made, then merged into main
  /// - `open`: committed after it was made, not merged
  /// - `fresh`: no commits of its own
  /// Each has an ignored `node_modules` and a tracked `build` folder.
  private static func makeFixture() async throws -> Fixture {
    let base = URL(fileURLWithPath: "/private/tmp").appending(path: "kage-cleanup-tests-\(UUID().uuidString)")
    let home = base.appending(path: "home")
    let repo = base.appending(path: "repo")
    try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    try await git(["init", "-q", "-b", "main"], in: repo)
    try write("node_modules/\n.build/\n", to: repo.appending(path: ".gitignore"))
    try write("tracked", to: repo.appending(path: "build/keep.txt"))
    try await git(["add", "-A"], in: repo)
    try await git(["commit", "-q", "-m", "base"], in: repo, date: "2020-01-01T00:00:00Z")
    let future = "@4000000000 +0000"
    for name in ["merged", "open", "fresh"] {
      try await git(["worktree", "add", "-q", "-b", "feat/\(name)", base.appending(path: name).path], in: repo)
    }
    for name in ["merged", "open"] {
      let worktree = base.appending(path: name)
      try write(name, to: worktree.appending(path: "\(name).txt"))
      try await git(["add", "-A"], in: worktree)
      try await git(["commit", "-q", "-m", name], in: worktree, date: future)
    }
    try await git(["merge", "-q", "--no-ff", "-m", "merge", "feat/merged"], in: repo, date: future)
    for name in ["repo", "merged", "open", "fresh"] {
      let root = base.appending(path: name)
      try write("x", to: root.appending(path: "node_modules/pkg/index.js"))
      try write("x", to: root.appending(path: "node_modules/pkg/node_modules/inner/index.js"))
      try write("y", to: root.appending(path: "packages/app/.build/out.o"))
    }
    return Fixture(base: base, home: home, repo: repo)
  }

  private static func run(
    _ mode: String,
    fixture: Fixture,
    prMerged: [URL] = [],
    delete: [String] = [],
    cacheMinimumKB: Int = 0
  ) async throws -> (lines: [String], status: Int32) {
    let input = DevCleanupScript.input(
      repositoryRoots: [fixture.repo.path],
      mergedWorktreePaths: prMerged.map(\.path),
      deletePaths: delete
    )
    let result = try await RemotePasteProcess.run(
      executableURL: URL(filePath: "/usr/bin/env"),
      arguments: ["HOME=\(fixture.home.path)", "PATH=/usr/bin:/bin:/usr/sbin:/sbin"]
        + DevCleanupScript.arguments(mode: mode, cacheMinimumKB: cacheMinimumKB),
      input: Data(input.utf8)
    )
    let text = String(bytes: result.stdout, encoding: .utf8) ?? ""
    return (text.split(separator: "\n").map(String.init), result.status)
  }

  private static func scan(_ fixture: Fixture, prMerged: [URL] = []) async throws -> [DevCleanupScript.Candidate] {
    let output = try await run("scan", fixture: fixture, prMerged: prMerged)
    #expect(output.status == 0)
    return DevCleanupScript.candidates(fromScanOutput: output.lines.joined(separator: "\n"))
  }

  @Test func listsIgnoredBuildOutputOnlyInWorktreesWhoseBranchWasMerged() async throws {
    let fixture = try await Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }

    let candidates = try await Self.scan(fixture)
    let artifacts = candidates.filter { $0.category == .mergedWorktreeBuildOutput }.map(\.path).sorted()

    let merged = fixture.worktree("merged").path
    #expect(artifacts == [merged + "/node_modules", merged + "/packages/app/.build"])
    #expect(candidates.allSatisfy { $0.kilobytes >= 0 })
    #expect(candidates.first { $0.path == merged + "/node_modules" }?.detail == "feat/merged")
  }

  @Test func aWorktreeWhosePullRequestMergedCountsEvenWithoutAncestry() async throws {
    let fixture = try await Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }

    let candidates = try await Self.scan(fixture, prMerged: [fixture.worktree("open")])
    let paths = Set(candidates.map(\.path))

    #expect(paths.contains(fixture.worktree("open").path + "/node_modules"))
    #expect(!paths.contains(fixture.worktree("fresh").path + "/node_modules"))
    #expect(!paths.contains(fixture.repo.path + "/node_modules"))
  }

  @Test func mergedModeNamesTheMergedWorktrees() async throws {
    let fixture = try await Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }

    let output = try await Self.run("merged", fixture: fixture)
    #expect(output.status == 0)
    #expect(
      DevCleanupScript.mergedWorktrees(fromOutput: output.lines.joined(separator: "\n")) == [
        fixture.worktree("merged").path
      ])
  }

  @Test func deleteRemovesOnlyWhatAFreshScanStillOffers() async throws {
    let fixture = try await Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }
    let offered = fixture.worktree("merged").appending(path: "node_modules")
    let notOffered = fixture.worktree("open").appending(path: "node_modules")
    let tracked = fixture.worktree("merged").appending(path: "build")

    let output = try await Self.run(
      "delete", fixture: fixture, delete: [offered.path, notOffered.path, tracked.path, "/"])
    let result = DevCleanupScript.deleteResult(fromOutput: output.lines.joined(separator: "\n"))

    #expect(result.deleted == [offered.path])
    #expect(Set(result.skipped) == [notOffered.path, tracked.path, "/"])
    #expect(!Self.exists(offered))
    #expect(Self.exists(notOffered))
    #expect(Self.exists(tracked.appending(path: "keep.txt")))
    #expect(Self.exists(fixture.worktree("merged").appending(path: "merged.txt")))
  }

  @Test func xcodeDataIsOfferedForAMissingOrMergedProjectButNotADisconnectedDrive() async throws {
    let fixture = try await Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }
    let derivedData = fixture.home.appending(path: "Library/Developer/Xcode/DerivedData")
    func project(_ name: String, workspace: String) throws -> URL {
      let folder = derivedData.appending(path: name)
      try FileManager.default.createDirectory(at: folder.appending(path: "Build"), withIntermediateDirectories: true)
      let plist = try PropertyListSerialization.data(
        fromPropertyList: ["WorkspacePath": workspace], format: .xml, options: 0)
      try plist.write(to: folder.appending(path: "info.plist"))
      return folder
    }
    let gone = try project("Gone-abc", workspace: fixture.base.appending(path: "deleted/App.xcodeproj").path)
    let merged = try project("Merged-def", workspace: fixture.worktree("merged").appending(path: "App.xcodeproj").path)
    let live = try project("Live-ghi", workspace: fixture.worktree("open").path)
    let unplugged = try project(
      "Unplugged-jkl", workspace: "/Volumes/KageNotMounted-\(UUID().uuidString)/App.xcodeproj")
    try FileManager.default.createDirectory(
      at: derivedData.appending(path: "ModuleCache.noindex"), withIntermediateDirectories: true)

    let candidates = try await Self.scan(fixture).filter { $0.category == .xcodeDerivedData }

    #expect(Set(candidates.map(\.path)) == [gone.path, merged.path])
    #expect(!candidates.contains { $0.path == live.path || $0.path == unplugged.path })
  }

  @Test func cachesAreOfferedAboveTheMinimumSize() async throws {
    let fixture = try await Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }
    let swiftpm = fixture.home.appending(path: "Library/Caches/org.swift.swiftpm")
    try Self.write(String(repeating: "x", count: 4096), to: swiftpm.appending(path: "blob"))

    let small = try await Self.run("scan", fixture: fixture, cacheMinimumKB: 1_000_000)
    let any = try await Self.run("scan", fixture: fixture, cacheMinimumKB: 0)

    let smallCaches = DevCleanupScript.candidates(fromScanOutput: small.lines.joined(separator: "\n"))
      .filter { $0.category == .packageCaches }
    let anyCaches = DevCleanupScript.candidates(fromScanOutput: any.lines.joined(separator: "\n"))
      .filter { $0.category == .packageCaches }
    #expect(smallCaches.isEmpty)
    #expect(anyCaches.map(\.path) == [swiftpm.path])
  }
}

/// Reading the script's output.
struct DevCleanupScriptOutputTests {
  @Test func ignoresNoiseAndMalformedLines() {
    let output =
      "Last login: today\nITEM\tbuild\t12\t/a/node_modules\tfeat/x\nITEM\tbogus\t1\t/b\t\n"
      + "ITEM\tcache\tnot-a-number\t/c\t\nITEM\tcache\t5\trelative\t\n"
    let candidates = DevCleanupScript.candidates(fromScanOutput: output)
    #expect(
      candidates == [
        .init(category: .mergedWorktreeBuildOutput, kilobytes: 12, path: "/a/node_modules", detail: "feat/x")
      ])
  }
}
