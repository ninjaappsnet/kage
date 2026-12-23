import AppKit
import Dependencies
import Foundation
import Sharing
import SwiftUI
import Testing

@testable import supacode

/// What an app from before is told while a command is open.
@MainActor
extension ClaudeRequestTests {
  private typealias Samples = ClaudeQuestionSamples

  private static func list(_ params: [String: String], _ requests: ClaudeRequests, _ waits: ClaudeWaits) throws
    -> ClaudeRequestList
  {
    var ends: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
    let end = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
    let params = ["surfaceID": Samples.tab.uuidString].merging(params) { $1 }
    ClaudeRequestRuntime.respond(
      .list, params: params, clientFD: ends[0], requests: requests, waits: waits, ownsTab: { _ in true },
      project: { _ in nil })
    let line = try #require(try end.readToEnd())
    let reply = try #require(try JSONSerialization.jsonObject(with: line) as? [String: Any])
    let json = try #require((reply["data"] as? [[String: String]])?.first?["json"])
    return try DeviceClaudeRequestsWire.list(Data(json.utf8))
  }

  @Test func anAppThatIsShownNoCommandIsToldThatAPermissionWaits() throws {
    let requests = ClaudeRequests(isOn: { true }, allowsCommands: { true })
    let waits = ClaudeWaits()
    let hook = FakeHookConnection()
    let id = UUID()
    #expect(requests.ask(id: id, tab: Samples.tab, command: ClaudeCommandSamples.command, from: hook.connection))
    waits.report(
      ProgramStatusReport(state: .blocked, kind: .permission, app: "claude-code", message: "Bash: ls -l"),
      tab: Samples.tab)
    let before = try Self.list([:], requests, waits)
    #expect(before == ClaudeRequestList(waiting: ClaudeWaiting(kind: .permission, words: "Bash: ls -l")))
    let today = try Self.list([ClaudeRequestQuery.withCommands: "1"], requests, waits)
    #expect(today.requests.map(\.id) == [id] && today.waiting == nil)
  }

  @Test func theSwitchInSettingsTurnsCommandsOnAndOff() throws {
    try withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      @Shared(.allowsClaudesCommandsFromDevices) var isOn
      #expect(!isOn)
      let host = NSHostingView(rootView: Form { ClaudeCommandsSettingsSection() }.formStyle(.grouped))
      host.frame = NSRect(x: 0, y: 0, width: 600, height: 600)
      host.layoutSubtreeIfNeeded()
      let shown = try #require(Self.switches(in: host).first)
      #expect(Self.switches(in: host).count == 1 && shown.state == .off)
      shown.performClick(nil)
      #expect(isOn)
      shown.performClick(nil)
      #expect(!isOn)
    }
  }

  private static func switches(in view: NSView) -> [NSSwitch] {
    (view as? NSSwitch).map { [$0] } ?? view.subviews.flatMap(switches)
  }
}
