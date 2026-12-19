import ConcurrencyExtras
import Darwin
import Foundation
import Testing

/// Copies of programs, signed ad hoc: the kernel hides the environment of macOS's own, and a copy of Kage's CLI has no
/// zmx beside it. macOS checks a program when it starts, and syspolicyd crashes when the file is gone by then, so a
/// copy is made once and stays.
nonisolated struct SignedPrograms {
  static let shared = SignedPrograms(
    folder: FileManager.default.temporaryDirectory.appending(path: "kage-test-programs", directoryHint: .isDirectory))

  var folder: URL

  private static let inWork = LockIsolated<[URL: Task<URL, any Error>]>([:])

  func copy(of original: URL) async throws -> URL {
    let kept = try folder.appending(path: Self.name(of: original))
    let task = Self.inWork.withValue { inWork in
      let task = inWork[kept] ?? Task { try await Self.make(kept, from: original) }
      inWork[kept] = task
      return task
    }
    return try await task.value
  }

  func link(named name: String, to original: URL, in folder: URL) async throws -> URL {
    let copy = try await copy(of: original)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let link = folder.appending(path: name)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: copy)
    return link
  }

  private static func name(of original: URL) throws -> String {
    var info = stat()
    try #require(lstat(original.path(percentEncoded: false), &info) == 0)
    return "\(original.lastPathComponent)-\(info.st_size)-\(info.st_mtimespec.tv_sec)"
  }

  private static func make(_ kept: URL, from original: URL) async throws -> URL {
    let path = kept.path(percentEncoded: false)
    guard !FileManager.default.fileExists(atPath: path) else { return kept }
    let folder = kept.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let draft = folder.appending(path: UUID().uuidString)
    try FileManager.default.copyItem(at: original, to: draft)
    try await sign(draft)
    guard renamex_np(draft.path(percentEncoded: false), path, UInt32(RENAME_EXCL)) != 0 else { return kept }
    try #require(errno == EEXIST)
    try FileManager.default.removeItem(at: draft)
    return kept
  }

  private static func sign(_ program: URL) async throws {
    let codesign = Process()
    codesign.executableURL = URL(filePath: "/usr/bin/codesign")
    codesign.arguments = ["--force", "--sign", "-", program.path(percentEncoded: false)]
    codesign.standardOutput = FileHandle.nullDevice
    codesign.standardError = FileHandle.nullDevice
    let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, any Error>) in
      codesign.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
      do { try codesign.run() } catch { continuation.resume(throwing: error) }
    }
    try #require(status == 0)
  }
}
