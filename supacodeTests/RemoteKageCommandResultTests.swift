import Foundation
import Testing

@testable import supacode

/// An older host doesn't know `host tab` (R5).
extension RemoteKageCommandResultTests {
  @Test func anOldCLIWithoutTheTabCommandNeedsAnUpdate() {
    #expect(
      RemoteKageCommandResult.error(exitCode: 64, stdout: "", stderr: "Error: Unexpected argument 'tab'\nUsage: ...")
        == .needsUpdate)
  }

  @Test func aCLIWhoseHostCommandHasNoTabSubcommandNeedsAnUpdate() {
    let stderr = """
      Error: Unknown option '-w'
      Usage: supacode host <subcommand>
        See 'supacode host --help' for more information.
      """
    #expect(RemoteKageCommandResult.error(exitCode: 64, stdout: "", stderr: stderr) == .needsUpdate)
    #expect(
      RemoteKageCommandResult.error(
        exitCode: 64, stdout: "", stderr: stderr.replacing("supacode host", with: "kage host"))
        == .needsUpdate)
  }

  @Test func anOldAppWithoutTheHostTabQueryNeedsAnUpdate() {
    #expect(
      RemoteKageCommandResult.error(exitCode: 1, stdout: "", stderr: "Error: Unknown resource: host-tab")
        == .needsUpdate)
  }

  @Test func aRefusalFromANewHostIsItsReason() {
    #expect(
      RemoteKageCommandResult.error(exitCode: 1, stdout: "", stderr: "Error: Tab not found: t1")
        == .commandFailed("Tab not found: t1"))
  }
}
