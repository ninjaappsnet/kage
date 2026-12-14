import AppKit
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct DebugWindowEventsTests {
  @Test func aClickNamesItsPointAndHowManyClicksItIs() {
    #expect(
      DebugWindowEvent.parse(RemoteKageFilesDebugCommand.parse("click:120,64"))
        == .click(CGPoint(x: 120, y: 64), count: 1))
    #expect(
      DebugWindowEvent.parse(RemoteKageFilesDebugCommand.parse("click:120,64,2"))
        == .click(CGPoint(x: 120, y: 64), count: 2))
    #expect(DebugWindowEvent.parse(RemoteKageFilesDebugCommand.parse("click:120")) == nil)
  }

  @Test func aKeyIsNamedOrTyped() {
    #expect(DebugWindowEvent.parse(RemoteKageFilesDebugCommand.parse("key:down")) == .key(.down))
    #expect(DebugWindowEvent.parse(RemoteKageFilesDebugCommand.parse("key:escape")) == .key(.escape))
    #expect(DebugWindowEvent.parse(RemoteKageFilesDebugCommand.parse("key:x")) == .key(.character("x")))
    #expect(DebugWindowEvent.parse(RemoteKageFilesDebugCommand.parse("key:")) == nil)
    #expect(DebugWindowEvent.parse(RemoteKageFilesDebugCommand.parse("open:/repo/a.txt")) == nil)
  }

  @Test func onlyASandboxRunsAStandInSSH() {
    let standIn = "/tmp/stand-in-ssh"
    #expect(
      DebugSSHExecutable.path(environment: [
        "KAGE_SSH_EXECUTABLE_OVERRIDE": standIn, "KAGE_SANDBOX_HOME": "/tmp/home",
      ]) == standIn)
    #expect(DebugSSHExecutable.path(environment: ["KAGE_SSH_EXECUTABLE_OVERRIDE": standIn]) == "/usr/bin/ssh")
    #expect(
      DebugSSHExecutable.path(environment: [
        "KAGE_SSH_EXECUTABLE_OVERRIDE": "ssh", "KAGE_SANDBOX_HOME": "/tmp/home",
      ]) == "/usr/bin/ssh")
    #expect(SSHCommand.sshExecutablePath == "/usr/bin/ssh")
  }
}
