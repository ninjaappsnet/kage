import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

nonisolated struct DevCleanupRunnerTests {
  private static let host = RemoteKageHost(name: "Mini", username: "me", address: "mini.tail.ts.net")

  @Test func thisMacRunsTheScriptWithItsOwnShell() throws {
    let invocation = try DevCleanupRunner.invocation(
      for: .thisMac(repositoryRoots: [], mergedWorktrees: []), mode: "scan"
    ).get()
    #expect(invocation.executableURL.path == "/bin/sh")
    #expect(Array(invocation.arguments.prefix(4)) == ["-c", DevCleanupScript.script, "kage-cleanup", "scan"])
  }

  @Test func aHostRunsTheSameScriptOverTheSharedConnectionWithoutATTY() throws {
    let invocation = try DevCleanupRunner.invocation(for: .host(Self.host, repositoryRoots: ["/r"]), mode: "delete")
      .get()
    let script = DevCleanupScript.arguments(mode: "delete")
    let expected = SSHCommand.invocation(
      host: RemoteHost(alias: "mini.tail.ts.net", username: "me"),
      executable: script[0],
      arguments: Array(script.dropFirst()),
      workingDirectory: nil,
      extraOptions: SSHCommand.backgroundProbeOptions + ["-T"]
    )
    #expect(invocation.executableURL == expected.executableURL)
    #expect(invocation.arguments == expected.arguments)
    #expect(!invocation.arguments.contains("-tt"))
  }

  @Test func anUnsafeHostIsRefused() {
    let host = RemoteKageHost(name: "Bad", username: "me", address: "-oProxyCommand=x")
    #expect(throws: DevCleanupError.self) {
      try DevCleanupRunner.invocation(for: .host(host, repositoryRoots: []), mode: "scan").get()
    }
  }

  @Test func sshFailingIsUnreachableAndAScriptFailureCarriesItsReason() {
    let target = DevCleanupTarget.host(Self.host, repositoryRoots: [])
    let unreachable = RemotePasteProcess.Result(status: 255, stdout: Data(), stderr: Data("timeout".utf8))
    #expect(
      DevCleanupRunner.output(of: unreachable, target: target)
        == .failure(DevCleanupError(message: "Couldn’t reach Mini.")))
    let failed = RemotePasteProcess.Result(
      status: 2, stdout: Data(), stderr: Data("noise\nkage-cleanup: unknown mode x\n".utf8))
    #expect(
      DevCleanupRunner.output(of: failed, target: target)
        == .failure(DevCleanupError(message: "kage-cleanup: unknown mode x")))
    let fine = RemotePasteProcess.Result(status: 0, stdout: Data("ITEM\n".utf8), stderr: Data())
    #expect(DevCleanupRunner.output(of: fine, target: target) == .success("ITEM\n"))
  }
}
