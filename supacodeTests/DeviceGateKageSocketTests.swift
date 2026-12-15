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
    #expect(run.error.hasSuffix(DeviceGateRefusal.kageNotRunning.message + "\n"), "\(run.error)")
    let last = try host.logEntries().last
    #expect(last?.event == .refused)
    #expect(last?.reason == DeviceGateRefusal.kageNotRunning.rawValue)
    #expect(last?.action == action)
    #expect(other.received.value.isEmpty)
    #expect(host.queries.value.isEmpty)
    #expect(host.commands.value.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func anActionGoesToTheKageTheGateFoundWhenItWasGivenNoSocket() async throws {
    let host = try DeviceGateHost(socketName: "pid-\(getpid())")
    defer { host.shutdown() }
    let device = try host.addDevice()
    let run = try await host.gate(
      "kage1 notifications-read \(Self.worktree) \(DeviceGateHost.notificationID)", as: device, .typing,
      extra: ["SUPACODE_SOCKET_PATH": "", "KAGE_SOCKET_DIRECTORY": host.root.path(percentEncoded: false)])
    #expect(run.status == 0, "\(run.error)")
    #expect(host.queries.value.map { $0["resource"] } == ["host-notifications"])
  }
}
