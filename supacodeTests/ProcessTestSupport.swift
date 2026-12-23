import Darwin
import Foundation

extension Process {
  /// Runs and awaits exit without blocking the calling thread; under the test
  /// main serial executor a blocking waitUntilExit() would monopolize main and
  /// stall every concurrently running test.
  func runToExit() async throws {
    let (exited, continuation) = AsyncStream<Void>.makeStream()
    terminationHandler = { _ in continuation.finish() }
    try run()
    for await _ in exited {}
    // Cancellation ends the iteration with the child still alive; reading
    // terminationStatus then would crash the whole test process.
    guard !Task.isCancelled else {
      if isRunning { terminate() }
      throw CancellationError()
    }
  }
}

/// Ends a zmx session once the process that runs the tests is gone. xcodebuild kills that process when a test exceeds
/// its time limit, which skips every `defer`, and a zmx session outlives the process that started it.
@MainActor
final class SessionGuard {
  private let process = Process()
  private let life = Pipe()

  init(zmx: URL, session: String, environment: [String: String]) throws {
    _ = fcntl(life.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC)
    process.executableURL = URL(filePath: "/bin/sh")
    let script = #"read -r _; for wait in 0 1 2; do sleep "$wait"; "$0" kill "$1"; done"#
    process.arguments = ["-c", script, zmx.path(percentEncoded: false), session]
    process.environment = environment
    process.standardInput = life
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
  }

  nonisolated deinit {}

  var isRunning: Bool { process.isRunning }

  /// What the kernel does when the process that runs the tests ends.
  func closeLife() throws { try life.fileHandleForWriting.close() }

  func stop() { process.terminate() }
}
