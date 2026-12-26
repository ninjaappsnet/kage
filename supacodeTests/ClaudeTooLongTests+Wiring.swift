import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

/// The way of a hook's queries through the app itself, up to what a device is told.
extension ClaudeTooLongTests {
  private typealias Kage = (manager: WorktreeTerminalManager, store: StoreOf<AppFeature>)

  private static func reply(_ respond: (Int32) -> Void) async throws -> [String: Any] {
    var ends: [Int32] = [-1, -1]
    try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
    respond(ends[0])
    let end = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
    var reply = Data()
    for try await byte in end.bytes { reply.append(byte) }
    return try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
  }

  @Test(.timeLimit(.minutes(1)), arguments: ClaudeRequestQuery.allCases)
  func theAppKnowsEveryQueryOfAHookAndOfTheGate(_ query: ClaudeRequestQuery) async throws {
    let surface = UUID()
    let kage: Kage = await ClaudeRequestTests.kage(showing: surface)
    let reply = try await Self.reply { end in
      SupacodeApp.handleQuery(
        resource: query.rawValue, params: ["surfaceID": surface.uuidString], clientFD: end,
        terminalManager: kage.manager, store: kage.store)
    }
    #expect((reply["error"] as? String)?.hasPrefix("Unknown resource") != true, "\(query): \(reply)")
  }

  @Test(.timeLimit(.minutes(1))) func whatTheHookSaysOfItsTabIsToldToTheDevice() async throws {
    let surface = UUID()
    let kage: Kage = await ClaudeRequestTests.kage(showing: surface)
    let requests = ClaudeRequests(isOn: { false }, allowsChanges: { true })
    let host = kage.manager.host(for: ClaudeRequestTests.worktree)
    host.registerSurfaceState(for: surface)
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    } operation: {
      host.handleProgramStatus(
        surfaceID: surface,
        report: ProgramStatusReport(
          state: .blocked, kind: .permission, app: "claude-code", message: "approve Write: a.txt"))
    }
    func ask(_ query: ClaudeRequestQuery, _ params: [String: String] = [:]) async throws -> [String: Any] {
      try await Self.reply { end in
        HostQueryRuntime.respond(
          resource: query.rawValue, params: params.merging(["surfaceID": surface.uuidString]) { $1 }, clientFD: end,
          terminalManager: kage.manager, store: kage.store, claudeRequests: requests)
      }
    }
    let says = try #require((try await ask(.owner)["data"] as? [[String: String]])?.first)
    let wait = try #require(says["wait"])
    #expect(try await ask(.tooLong, ["tool": "Write", "wait": wait])["ok"] as? Bool == true)
    let list = try #require((try await ask(.list, ["reasons": "1"])["data"] as? [[String: String]])?.first)
    let waiting = try DeviceClaudeRequestsWire.list(Data(try #require(list["json"]).utf8)).waiting
    #expect(waiting?.reason == .changeTooLong && waiting?.words == "approve Write: a.txt")
  }
}
