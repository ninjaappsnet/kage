import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

extension DeviceGateStartClaudeTests {
  nonisolated struct Start: Equatable {
    var because: String?
    var words: String?
  }

  private static let session = DeviceGateHost.session

  private static func startsChat(in host: DeviceGateHost, _ access: DeviceAccess = .view) throws -> DeviceGateStream {
    try host.openGate("kage1 chat \(session) starting", as: try host.addDevice(), access)
  }

  private struct ClaudeToCome {
    let claudes: SessionClaudes
    let started: SessionClaudes.Started
    /// It isn't there before this file is.
    let sign: URL

    func comes() async throws -> pid_t {
      try Data().write(to: sign)
      return try await claudes.pid(started)
    }
  }

  private static func claudeToCome(in host: DeviceGateHost) async throws -> ClaudeToCome {
    let claudes = SessionClaudes(host: host)
    let line = try await claudes.claude()
    let sign = host.root.appending(path: "comes")
    try await claudes.run("while [ ! -e '\(sign.path(percentEncoded: false))' ]; do sleep 0.05; done", line.text)
    return ClaudeToCome(claudes: claudes, started: line.started, sign: sign)
  }

  @Test(.timeLimit(.minutes(2)))
  func aChatSaysWhyClaudeIsNotReadyAndOpensEmptyOnceItIsIdleThoughKageKnowsOfNoClaude() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let toCome = try await Self.claudeToCome(in: host)
    let chat = try Self.startsChat(in: host)
    defer { chat.stop() }
    #expect(await chat.waits { chat.starts == [Start()] })
    let pid = try await toCome.comes()
    #expect(await chat.waits { chat.starts.last == Start(because: "noStateFile") })
    let claude = FakeClaude(pid: pid, folder: host.paths.home.appending(path: ".claude", directoryHint: .isDirectory))
    try claude.makesItsFolders()
    try claude.isIn(FakeClaude.first, status: "waiting")
    #expect(await chat.waits { chat.starts.last == Start(because: "asks") })
    #expect(chat.opened.isEmpty)
    try claude.isIn(FakeClaude.first, status: "idle")
    #expect(await chat.waits { !chat.opened.isEmpty })
    #expect(chat.opened == [DeviceChatPage(conversation: FakeClaude.first, from: 0, upTo: 0, entries: [])])
    try claude.write(ClaudeRow.user("the first message"), to: FakeClaude.first)
    #expect(await chat.waits(for: "the first message"))
    #expect(!chat.holds("unreadable"))
    claude.end()
    #expect(await chat.waits(for: "ended"))
    #expect(await chat.exitStatus() == 0)
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeAtWorkWithoutAConversationIsNotReadyAndOneWithRowsOpensAsItIs() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let line = try await claudes.claude()
    try await claudes.run(line.text)
    let claude = try claudes.talks(try await claudes.pid(line.started))
    try claude.isIn(FakeClaude.first, status: "busy")
    let chat = try Self.startsChat(in: host)
    defer { chat.stop() }
    #expect(await chat.waits { chat.starts == [Start()] })
    try claude.write(ClaudeRow.user("written at the Mac"), to: FakeClaude.first)
    #expect(await chat.waits { !chat.opened.isEmpty })
    #expect(chat.opened.first?.entries.count == 1)
  }

  @Test(.timeLimit(.minutes(2)))
  func aClaudeWithoutAStateFileIsNeverCalledUnreadable() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claudes = SessionClaudes(host: host)
    let line = try await claudes.claude()
    try await claudes.run(line.text)
    host.lists(try await claudes.pid(line.started))
    let chat = try Self.startsChat(in: host)
    defer { chat.stop() }
    #expect(await chat.waits { chat.starts == [Start(because: "noStateFile")] })
    _ = try await host.run(URL(filePath: "/bin/sleep"), ["7"])
    try chat.closeInput()
    #expect(await chat.exitStatus() == 0)
    #expect(!chat.holds("unreadable") && chat.opened.isEmpty)
    #expect(chat.starts.count == 1, "\(chat.starts)")
  }

  @Test(.timeLimit(.minutes(2)))
  func aTrustQuestionIsToldInClaudesWordsAndNothingIsTypedAtIt() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claude = try await TalkingClaude.start(in: host, status: "none", isListed: false)
    let waits = ClaudeRequestList(
      requests: [], waiting: ClaudeWaiting(kind: .permission, words: "trust this folder"))
    let json = try #require(String(data: JSONEncoder().encode(waits), encoding: .utf8))
    host.replies.setValue(["claude-requests": ["json": json]])
    let chat = try Self.startsChat(in: host)
    defer { chat.stop() }
    #expect(await chat.waits { chat.starts.last == Start(because: "asks", words: "trust this folder") })
    let channel = try await SayChannel.open(host, as: try host.addDevice())
    #expect(try await channel.say("hello", conversation: FakeClaude.first)?.hasPrefix("notTyped") == true)
    channel.stream.stop()
    try chat.closeInput()
    #expect(await chat.exitStatus() == 0)
    #expect(claude.typed.isEmpty && claude.answers.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func aShellThatHasNotReadTheLineYetIsTheReason() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let toCome = try await Self.claudeToCome(in: host)
    let device = try host.addDevice()
    let typing = try host.openGate("kage1 type \(Self.session)", as: device, .typing)
    #expect(await typing.waits { !typing.bytes.isEmpty })
    try typing.send(Data("claude\n".utf8))
    let chat = try Self.startsChat(in: host)
    defer { chat.stop() }
    #expect(await chat.waits { chat.starts.last == Start(because: "shellBusy") })
    typing.stop()
    _ = try await toCome.comes()
    #expect(await chat.waits { chat.starts.last == Start(because: "noStateFile") })
  }

  @Test(.timeLimit(.minutes(2)))
  func aShellWithNothingToRunMeansThatClaudeWasNotFound() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    try await host.startSession(running: "command-that-is-nowhere")
    let chat = try Self.startsChat(in: host)
    defer { chat.stop() }
    #expect(await chat.waits { chat.starts.last == Start(because: "notRunning") })
    #expect(chat.starts.allSatisfy { $0.because == nil || $0.because == "notRunning" }, "\(chat.starts)")
  }

  @Test(.timeLimit(.minutes(2)))
  func theSearchForClaudeEndsWithItsChannel() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    _ = try await Self.claudeToCome(in: host)
    let chat = try Self.startsChat(in: host)
    #expect(await chat.waits { !chat.starts.isEmpty })
    let left = ContinuousClock.now
    try chat.closeInput()
    let exit = try #require(await chat.exit())
    #expect(exit.status == 0)
    #expect(exit.instant - left < .seconds(5))
  }

  @Test(.timeLimit(.minutes(2)))
  func onlyAnAppThatAsksForItHearsThatClaudeIsStartingAndOnlyForASessionOfTheSnapshot() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    _ = try await Self.claudeToCome(in: host)
    let device = try host.addDevice()
    let plain = try await host.gate("kage1 chat \(Self.session)", as: device, .view)
    #expect(plain.status == 77 && plain.output.isEmpty)
    for wrong in [
      "kage1 chat \(DeviceGateHost.unlistedSession) starting", "kage1 chat \(Self.session) starting x",
      "kage1 chat starting", "kage1 chat \(Self.session) started",
    ] {
      let run = try await host.gate(wrong, as: device, .view)
      #expect(run.status == 77 && run.output.isEmpty, "\(wrong) \(run)")
    }
    let known = String(repeating: "0a", count: 32)
    let reopened = try host.openGate("kage1 chat \(Self.session) c 10 \(known) starting", as: device, .view)
    defer { reopened.stop() }
    #expect(await reopened.waits { !reopened.starts.isEmpty })
  }

  @Test(.timeLimit(.minutes(2)))
  func theFirstMessageOfAClaudeKageKnowsNothingOfArrivesInThePersonsOwnWords() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let claude = try await TalkingClaude.start(in: host, isListed: false)
    let chat = try Self.startsChat(in: host)
    defer { chat.stop() }
    #expect(await chat.waits { !chat.opened.isEmpty })
    let conversation = try #require(chat.opened.first?.conversation)
    let text = "-5 degrees, \"isn't it\" $HOME?\n!two lines"
    let channel = try await SayChannel.open(host, as: try host.addDevice())
    #expect(try await channel.say(text, conversation: conversation) == "typedAndReturned")
    channel.stream.stop()
    #expect(try await host.eventually { claude.messages.count == 1 })
    #expect(claude.messages.first?.trimmingCharacters(in: .whitespacesAndNewlines) == text)
    #expect(claude.commands.isEmpty)
  }
}

nonisolated extension DeviceGateStream {
  fileprivate var opened: [DeviceChatPage] {
    frames.compactMap { if case .opened(let page) = $0 { page } else { nil } }
  }

  fileprivate var starts: [DeviceGateStartClaudeTests.Start] {
    bytes.split(separator: UInt8(ascii: "\n")).compactMap { line in
      let frame = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
      let start = (frame?["starting"] as? [String: Any]).map { $0["_0"] as? [String: Any] ?? $0 }
      return start.map { .init(because: $0["because"] as? String, words: $0["words"] as? String) }
    }
  }
}

extension FakeClaude {
  fileprivate func makesItsFolders() throws {
    for name in ["sessions", "projects/-tmp-project"] {
      try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
    }
  }
}
