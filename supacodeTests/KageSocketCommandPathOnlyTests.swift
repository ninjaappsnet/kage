import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct KageSocketCommandPathOnlyTests {
  @Test(.timeLimit(.minutes(2)))
  func socketPrintsOnlyTheGivenSocketWhileTheFolderHoldsOthers() async throws {
    let folder = try KageSocketFolder()
    defer { folder.remove() }
    let other = try FakeKage(at: folder.socketOfThisProcess)
    defer { other.shutdown() }
    try #require(FileManager.default.createFile(atPath: folder.sockets + "/pid-1", contents: nil))
    let given = try FakeKage(at: folder.home + "/pid-\(getpid())")
    defer { given.shutdown() }
    let run = try await KageCLI.run(
      ["socket"], socketDirectory: folder.sockets, home: folder.home,
      ["KAGE_SOCKET_PATH_ONLY": "1", "SUPACODE_SOCKET_PATH": given.socket])
    #expect(run.status == 0, "\(run.error)")
    #expect(run.output == given.socket + "\n")
    #expect(other.received.value.isEmpty)
    #expect(given.received.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)), arguments: [false, true])
  func withoutALiveGivenSocketSocketSaysKageIsNotRunning(_ folderIsUnreadable: Bool) async throws {
    let folder = try KageSocketFolder()
    defer { folder.remove() }
    let other = try FakeKage(at: folder.socketOfThisProcess)
    defer { other.shutdown() }
    try #require(FileManager.default.createFile(atPath: folder.sockets + "/pid-1", contents: nil))
    let gone = try ShortLivedProcess()
    await gone.end()
    #expect(kill(gone.pid, 0) == -1)
    if folderIsUnreadable { try #require(chmod(folder.sockets, 0) == 0) }
    defer { chmod(folder.sockets, 0o755) }
    for given in [folder.home + "/pid-\(gone.pid)", "", nil] {
      var environment = ["KAGE_SOCKET_PATH_ONLY": "1"]
      environment["SUPACODE_SOCKET_PATH"] = given
      let run = try await KageCLI.run(["socket"], socketDirectory: folder.sockets, home: folder.home, environment)
      #expect(run.status == 69, "\(String(describing: given)): \(run.error)")
      #expect(run.error == "Error: Kage isn't running.\n", "\(String(describing: given))")
      #expect(run.output.isEmpty, "\(String(describing: given))")
    }
    #expect(other.received.value.isEmpty)
  }
}
