import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// What becomes of the gates that wait for a phone, over this Mac's real SSH server, when the phone goes silent and
/// when it only beats. The limit is 24 s here, a look every 2 s.
@MainActor
@Suite(.serialized)
struct DeviceGateLostPhoneTests {
  private static let limit = 24
  private static let look = 2
  /// Three looks that saw a beat, with room for a busy Mac.
  private static let untilArmed = 14

  @Test(.timeLimit(.minutes(4)))
  func everyWaitingGateLeavesWhenItsPhoneWentSilent() async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit)
    defer { phone.stop() }
    var gates: [BeatingPhone.Gate] = []
    for kind in WaitingGate.allCases { gates.append(try await phone.open(kind)) }
    _ = try await phone.waits(Self.untilArmed)
    let servers = phone.processes("sshd")
    #expect(gates.allSatisfy { $0.process.isRunning })
    #expect(servers.count == gates.count)

    for gate in gates { gate.client.freeze() }
    _ = try await phone.waits(Self.limit + 5 * Self.look) { !gates.contains(where: \.process.isRunning) }
    for gate in gates { #expect(!gate.process.isRunning, "\(gate.kind) still waits") }
    #expect(servers.allSatisfy { $0.isRunning }, "Kage ended an sshd")
    for gate in gates { gate.client.goOn() }
    for gate in gates where !gate.process.isRunning {
      #expect(await gate.client.exitStatus() == 0, "\(gate.kind) \(gate.client.errorText)")
    }
  }

  @Test(.timeLimit(.minutes(4)))
  func aGateOverIPv6LeavesToo() async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit)
    defer { phone.stop() }
    let gate = try await phone.open(.typing, at: "::1")
    _ = try await phone.waits(Self.untilArmed)
    #expect(gate.process.isRunning)
    gate.client.freeze()
    #expect(
      try await phone.waits(Self.limit + 5 * Self.look) { !gate.process.isRunning }, "the gate over ::1 still waits")
  }

  @Test(.timeLimit(.minutes(4)))
  func aMessageSentJustBeforeThePhoneVanishedIsTypedAndItsGateLeavesAfterwards() async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit)
    defer { phone.stop() }
    let gate = try await phone.open(.answeredMessage)
    let servers = phone.processes("sshd")
    _ = try await phone.waits(Self.untilArmed)
    try phone.say("the last made-up message", gate.client)
    _ = try await phone.waits(1)
    gate.client.freeze()
    #expect(try await phone.waits(15) { phone.messages.last == "the last made-up message" })
    #expect(
      try await phone.waits(2 * Self.limit) { !gate.process.isRunning }, "the gate still waits after its last message")
    #expect(phone.messages == ["a made-up message", "the last made-up message"])
    #expect(servers.allSatisfy { $0.isRunning }, "Kage ended the sshd")
  }

  @Test(.timeLimit(.minutes(4)))
  func nothingAGateWritesNamesItsConnection() async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit)
    defer { phone.stop() }
    let gate = try await phone.open(.typing)
    let port = try await phone.port(gate)
    let sshd = try #require(phone.processes("sshd").first)
    _ = try await phone.waits(Self.untilArmed)
    gate.client.freeze()
    let hasLeft = try await phone.waits(Self.limit + 5 * Self.look) { !gate.process.isRunning }
    try #require(hasLeft, "the gate still waits")
    gate.client.goOn()
    #expect(await gate.client.exitStatus() == 0)
    #expect(gate.client.errorText.isEmpty)

    let home = phone.host.paths.home
    let entries = try phone.host.logEntries()
    #expect(entries.map(\.event) == [.connected, .action])
    for (file, words) in phone.wordsOfFiles(in: home) {
      let name = file.lastPathComponent
      #expect(!words.contains(port), "the phone's port is in \(name)")
      #expect(!words.contains(String(phone.server.port)), "the Mac's port is in \(name)")
      #expect(words.contains("127.0.0.1") == (name == "device-log.ndjson"), "an address is in \(name)")
      #expect(words.contains(String(sshd.pid)) == (name == "sshd-\(sshd.pid).json"), "the sshd is in \(name)")
    }
  }

  @Test(.timeLimit(.minutes(5)))
  func severalGatesOfOneConnectionAllLeave() async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit)
    defer { phone.stop() }
    let connection = try await phone.openShared(.view, "shared")
    var gates: [BeatingPhone.Gate] = []
    for kind in [WaitingGate.screen, .chat, .claudesRequests] { gates.append(try await phone.open(kind, on: "shared")) }
    let servers = phone.processes("sshd")
    #expect(servers.count == 1)
    _ = try await phone.waits(Self.untilArmed)
    #expect(gates.allSatisfy { $0.process.isRunning })
    connection.freeze()
    let longest = gates.count * (Self.limit + 2 * Self.look) + Self.look
    _ = try await phone.waits(longest) { !gates.contains(where: \.process.isRunning) }
    for gate in gates { #expect(!gate.process.isRunning, "\(gate.kind) still waits") }
    #expect(servers.allSatisfy { $0.isRunning }, "Kage ended the sshd")
  }

  @Test(.timeLimit(.minutes(5)))
  func anIdlePhoneThatOnlyBeatsKeepsEveryGateAlsoWithShortSilences() async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit)
    defer { phone.stop() }
    var gates: [WaitingGate: BeatingPhone.Gate] = [:]
    for kind in WaitingGate.allCases { gates[kind] = try await phone.open(kind) }
    let all = Array(gates.values)
    _ = try await phone.waits(2 * Self.limit + 2 * Self.look)
    for _ in 0..<3 {
      for gate in all { gate.client.freeze() }
      _ = try await phone.waits(Self.limit / 2)
      for gate in all { gate.client.goOn() }
      _ = try await phone.waits(2 * Self.look)
    }
    for gate in all where !gate.process.isRunning {
      let status = await gate.client.exitStatus()
      Issue.record("\(gate.kind) left with \(status ?? -1): \(gate.client.errorText)")
    }
    guard all.allSatisfy(\.process.isRunning) else { return }
    try await everyGateStillAnswers(gates, phone)
  }

  private func everyGateStillAnswers(_ gates: [WaitingGate: BeatingPhone.Gate], _ phone: BeatingPhone) async throws {
    let clients = gates.mapValues(\.client)
    let say = try #require(clients[.answeredMessage])
    #expect(try await phone.isAnswered("another made-up message", say))
    let chat = try #require(clients[.chat])
    let file = try FileHandle(forWritingTo: phone.conversation)
    try file.seekToEnd()
    try file.write(contentsOf: ClaudeRow.says("a later answer"))
    try file.close()
    #expect(await chat.waits(for: "a later answer"))
    let files = try #require(clients[.projectFiles])
    try files.send(RemoteFileWire.encodeLine(RemoteFileRequest.hello(id: 71)) + Data("\n".utf8))
    #expect(await files.waits(for: "71"))
    let named = try #require(clients[.namedFiles])
    try named.send(RemoteFileWire.encodeLine(DeviceNamedFilesRequest.hello(id: 72)) + Data("\n".utf8))
    #expect(await named.waits(for: "72"))
    let requests = try #require(clients[.claudesRequests])
    let id = UUID()
    let list = ClaudeRequestList(
      requests: [
        ClaudeRequest(
          id: id,
          questions: try #require(
            ClaudeQuestions(input: ClaudeQuestionSamples.input(ClaudeQuestionSamples.colour))?.questions))
      ])
    let json = try #require(String(data: try JSONEncoder().encode(list), encoding: .utf8))
    phone.kage.list.setValue(json)
    #expect(await requests.waits(for: id.uuidString))
    let screen = try #require(clients[.screen])
    try #require(clients[.typing]).send(Data("late".utf8))
    #expect(await screen.waits(for: "late"))
    #expect(phone.claude.draft.hasSuffix("late") || phone.claude.prompt.hasSuffix("late"))
  }
}
