import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import supacode

/// A plan's way through the app itself: every query as the hook and the gate send it, by the app's own routing.
extension ClaudePlanTests {
  private struct Kage {
    var manager: WorktreeTerminalManager
    var store: StoreOf<AppFeature>
    var surface: UUID
    var requests = ClaudeRequests(isOn: { false }, sendsPlansBack: { true })

    /// The end stays open until Kage closes it, which for a plan it keeps is when the plan is answered.
    @MainActor
    func ask(_ query: ClaudeRequestQuery, _ params: [String: String] = [:]) throws -> FileHandle {
      var ends: [Int32] = [-1, -1]
      try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
      SupacodeApp.handleQuery(
        resource: query.rawValue, params: params.merging(["surfaceID": surface.uuidString]) { $1 },
        clientFD: ends[0], terminalManager: manager, store: store, claudeRequests: requests)
      return FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
    }

    @MainActor
    func reply(_ query: ClaudeRequestQuery, _ params: [String: String] = [:]) async throws -> [String: String] {
      try await Self.read(try ask(query, params))
    }

    @MainActor
    func list(_ params: [String: String]) async throws -> ClaudeRequestList {
      let json = try #require(try await reply(.list, params)["json"])
      return try DeviceClaudeRequestsWire.list(Data(json.utf8))
    }

    static func read(_ end: FileHandle) async throws -> [String: String] {
      var bytes = Data()
      for try await byte in end.bytes { bytes.append(byte) }
      let reply = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
      try #require(reply["ok"] as? Bool == true, "\(reply)")
      return (reply["data"] as? [[String: String]])?.first ?? [:]
    }
  }

  private static func kage(_ requests: ClaudeRequests? = nil) async -> Kage {
    let surface = UUID()
    let (manager, store) = await ClaudeRequestTests.kage(showing: surface)
    let kage = Kage(manager: manager, store: store, surface: surface)
    return requests.map { Kage(manager: manager, store: store, surface: surface, requests: $0) } ?? kage
  }

  @Test(.timeLimit(.minutes(1))) func aPlanGoesThroughTheAppToTheDeviceAndItsWordsBack() async throws {
    let kage = await Self.kage()
    #expect(try await kage.reply(.owner)["mayAnswerPlans"] == "1")
    let id = UUID()
    let hook = try kage.ask(
      .ask, ["id": id.uuidString, "tool": ClaudePlan.toolName, "plan": ClaudePlanSamples.text])
    let older = ["commands": "1", "changes": "1", "reasons": "1"]
    #expect(try await kage.list(older) == ClaudeRequestList())
    let listed = ClaudeRequest(id: id, plan: ClaudePlanSamples.plan)
    #expect(try await kage.list(older.merging(["plans": "1"]) { $1 }).requests == [listed])

    let answer = ClaudeRequestAnswer(request: id, tap: UUID(), decision: ClaudePlanSamples.sentBack)
    let json = try #require(String(bytes: try JSONEncoder().encode(answer), encoding: .utf8))
    #expect(try await kage.reply(.answer, ["answer": json])["reply"] == ClaudeAnswerReply.sent.rawValue)
    let handed = try #require(try await Kage.read(hook)["json"])
    #expect(try JSONDecoder().decode(ClaudeRequestAnswer.self, from: Data(handed.utf8)) == answer)
  }

  /// With the looks Kage itself takes, at a file below this repository's build folder.
  @Test(.timeLimit(.minutes(1)), arguments: [true, false])
  func anApprovalGoesThroughTheAppOnlyWhileTheFileIsAsShown(_ isAsShown: Bool) async throws {
    let folder = KageSources.root.appending(path: ".build/made-up-plans-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.resolvingSymlinksInPath().appending(path: "made-up.md")
    try Data(ClaudePlanSamples.text.utf8).write(to: file)
    let kage = await Self.kage(ApprovingKage(.changesFiles, tried: ["2.1.358"]).requests)
    #expect(try await kage.reply(.owner)["mayApprovePlans"] == "1")
    let id = UUID()
    let hook = try kage.ask(
      .ask,
      [
        "id": id.uuidString, "tool": ClaudePlan.toolName, "plan": ClaudePlanSamples.text,
        "file": file.path(percentEncoded: false), "version": "2.1.358",
      ])
    let older = ["commands": "1", "changes": "1", "reasons": "1", "plans": "1"]
    #expect(try await kage.list(older).requests == [ClaudeRequest(id: id, plan: ClaudePlanSamples.plan)])
    let listed = try await kage.list(older.merging(["approvals": "1"]) { $1 }).requests
    #expect(listed.map { $0.plan?.approval } == [.offered(.changesFiles)])
    if !isAsShown { try Data("# Another\n".utf8).write(to: file) }
    let answer = ClaudeRequestAnswer.approve(id, .changesFiles)
    let json = try #require(String(bytes: try JSONEncoder().encode(answer), encoding: .utf8))
    let reply = try await kage.reply(.answer, ["answer": json])["reply"]
    #expect(reply == (isAsShown ? ClaudeAnswerReply.sent : .changed).rawValue)
    if isAsShown {
      let handed = try #require(try await Kage.read(hook)["json"])
      #expect(try JSONDecoder().decode(ClaudeRequestAnswer.self, from: Data(handed.utf8)) == answer)
    }
  }

  @Test(.timeLimit(.minutes(1))) func thatAPlanIsTooLongGoesThroughTheAppToTheDevice() async throws {
    let kage = await Self.kage()
    let host = kage.manager.host(for: ClaudeRequestTests.worktree)
    host.registerSurfaceState(for: kage.surface)
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    } operation: {
      host.handleProgramStatus(
        surfaceID: kage.surface,
        report: ProgramStatusReport(
          state: .blocked, kind: .permission, app: "claude-code", message: ClaudePlanSamples.words))
    }
    let wait = try #require(try await kage.reply(.owner)["wait"])
    _ = try await kage.reply(.tooLong, ["tool": ClaudePlan.toolName, "wait": wait])
    var waiting: ClaudeWaiting?
    for _ in 0..<100 where waiting == nil {
      waiting = try await kage.list(["reasons": "1", "plans": "1"]).waiting
      if waiting == nil { try await ClaudeHookBench.pause(0.05) }
    }
    #expect(waiting?.reason == .planTooLong && waiting?.words == ClaudePlanSamples.words)
  }
}
