import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateStartClaudeTests {
  nonisolated static let worktree = DeviceGateHost.encodedWorktreeID
  nonisolated static let tab = DeviceGateHost.newTabID
  nonisolated static let kagesQuery = "host-claude-tab"

  static func host(answering tab: String? = "open") throws -> DeviceGateHost {
    let host = try DeviceGateHost()
    host.newTabAccounts.setValue([DeviceGateHost.worktreeID: "work", DeviceGateHost.otherWorktreeID: "work"])
    host.replies.setValue([kagesQuery: tab.map { ["tab": $0] } ?? [:]])
    return host
  }

  nonisolated static func command(
    _ worktree: String = worktree, _ tab: String = tab, _ account: String = "work"
  ) -> String { "kage1 claude-new \(worktree) \(tab) \(account)" }

  @Test(.timeLimit(.minutes(2)), arguments: ["open", "closed"])
  func kageItselfIsAskedForExactlyThatFolderTabAndAccountAndItsAnswerIsHandedOn(_ answer: String) async throws {
    let host = try Self.host(answering: answer)
    defer { host.shutdown() }
    let device = try host.addDevice()
    for worktree in [Self.worktree, DeviceGateHost.encodedOtherWorktreeID] {
      let run = try await host.gate(Self.command(worktree), as: device, .typing)
      #expect(run.status == 0, "\(run)")
      #expect(run.output == "{\"tab\":\"\(answer)\"}\n")
    }
    let asked = [Self.worktree, DeviceGateHost.encodedOtherWorktreeID].map {
      ["resource": Self.kagesQuery, "action": "open", "worktreeID": $0, "tabID": Self.tab, "accountID": "work"]
    }
    #expect(host.queries.value == asked)
    #expect(host.commands.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func aDeviceThatMayOnlyViewIsRefusedAndToldSo() async throws {
    let host = try Self.host()
    defer { host.shutdown() }
    let run = try await host.gate(Self.command(), as: try host.addDevice(), .view)
    #expect(run.status == 77 && run.output.isEmpty)
    #expect(run.error == DeviceGateRefusal.needsTypingKey.message + "\n")
    #expect(host.queries.value.isEmpty)
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      command("%2Fnowhere%2F"), command(worktree, tab, "gone"), "kage1 claude-new", "kage1 claude-new \(worktree)",
      "kage1 claude-new \(worktree) \(tab)", "kage1 claude-new \(worktree) nope work",
      "kage1 claude-new \(worktree) \(tab) work --input=id",
    ])
  func whatTheSnapshotDoesNotHaveOrIsNoRequestOpensNothing(_ command: String) async throws {
    let host = try Self.host()
    defer { host.shutdown() }
    let run = try await host.gate(command, as: try host.addDevice(), .typing)
    #expect(run.status == 77 && run.output.isEmpty, "\(run)")
    #expect(run.error != DeviceGateRefusal.unknownAction.message + "\n")
    #expect(host.queries.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func aKageThatCanNotStartClaudeForADeviceIsNotAsked() async throws {
    let host = try Self.host()
    defer { host.shutdown() }
    host.newTabAccounts.setValue([:])
    let run = try await host.gate(Self.command(), as: try host.addDevice(), .typing)
    #expect(run.status == 77 && run.error != DeviceGateRefusal.unknownAction.message + "\n", "\(run)")
    #expect(host.queries.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func whatKageRefusesIsCertainAndComesWithItsReason() async throws {
    let host = try Self.host()
    defer { host.shutdown() }
    host.refusals.setValue([Self.kagesQuery: "This Mac has no Claude account work."])
    let run = try await host.gate(Self.command(), as: try host.addDevice(), .typing)
    #expect(run.status == 77 && run.output.isEmpty)
    #expect(run.error == "This Mac has no Claude account work.\n")
    #expect(try host.logEntries().last?.event == .refused)
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["nothing", "another word", "a broken connection"])
  func anAnswerThatDoesNotSayWhetherThereIsATabIsNotCertain(_ answer: String) async throws {
    let host = try Self.host(answering: answer == "another word" ? "maybe" : nil)
    defer { host.shutdown() }
    if answer == "a broken connection" { host.breaksOff.setValue([Self.kagesQuery]) }
    let run = try await host.gate(Self.command(), as: try host.addDevice(), .typing)
    #expect(run.status == 1 && run.output.isEmpty, "\(run)")
    #expect(host.queries.value.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func aRequestNeverReachesAnotherKageThanTheOneThatShowedTheFolder() async throws {
    let lifetime = try ShortLivedProcess()
    let host = try DeviceGateHost(socketName: "pid-\(lifetime.pid)")
    defer { host.shutdown() }
    host.newTabAccounts.setValue([DeviceGateHost.worktreeID: "work"])
    host.beforeSnapshot.setValue { await lifetime.end() }
    let other = try FakeKage(at: host.root.appending(path: "k/pid-\(getpid())").path(percentEncoded: false))
    defer { other.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate(Self.command(), as: device, .typing, extra: ["KAGE_SOCKET_PATH_ONLY": "0"])
    #expect(run.status == 69 && run.output.isEmpty, "\(run)")
    #expect(other.received.value.isEmpty && host.queries.value.isEmpty)
  }
}
