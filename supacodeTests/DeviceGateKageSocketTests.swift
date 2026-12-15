import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceGateKageSocketTests {
  nonisolated private static let worktree = DeviceGateHost.encodedWorktreeID

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [
      ("kage1 tab-start \(worktree) \(DeviceGateHost.secondTabID)", "tab-start"),
      ("kage1 tab-close \(worktree) \(DeviceGateHost.secondTabID)", "tab-close"),
      ("kage1 tab-new \(worktree) \(DeviceGateHost.newTabID)", "tab-new"),
      ("kage1 tab-new \(worktree) \(DeviceGateHost.newTabID) claude work", "tab-new"),
      ("kage1 notifications-read \(worktree) \(DeviceGateHost.notificationID)", "notifications-read"),
      ("kage1 pull-request \(worktree) 1 merge", "pull-request"),
    ])
  func anActionWhoseKageWentAwayFailsAndNoOtherKageReceivesIt(_ command: String, _ action: String) async throws {
    let lifetime = try ShortLivedProcess()
    let host = try DeviceGateHost(socketName: "pid-\(lifetime.pid)")
    defer { host.shutdown() }
    host.beforeSnapshot.setValue { await lifetime.end() }
    let other = try FakeKage(at: host.root.appending(path: "k/pid-\(getpid())").path(percentEncoded: false))
    defer { other.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate(command, as: device, .typing, extra: ["KAGE_SOCKET_PATH_ONLY": "0"])
    #expect(try host.logEntries().contains { $0.event == .action && $0.action == action }, "\(run.error)")
    #expect(run.status == 69, "\(run.error)")
    #expect(run.error.contains("Kage isn't running"), "\(run.error)")
    #expect(other.received.value.isEmpty)
    #expect(host.queries.value.isEmpty)
    #expect(host.commands.value.isEmpty)
  }
}
