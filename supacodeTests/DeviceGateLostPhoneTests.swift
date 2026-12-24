import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// What becomes of the gates that wait for a phone, over this Mac's real SSH server, when the phone goes silent and
/// when it only beats, with an sshd that listens and with one that is handed its connection. The limit is 24 s here, a
/// look every 2 s.
@MainActor
@Suite(.serialized)
struct DeviceGateLostPhoneTests {
  private static let limit = 24
  private static let look = 2
  /// Three looks that saw a beat, with room for a busy Mac.
  private static let untilArmed = 14

  @Test(.timeLimit(.minutes(4)), arguments: SSHDStart.allCases)
  func everyWaitingGateLeavesWhenItsPhoneWentSilent(_ start: SSHDStart) async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit, start)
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

  @Test(.timeLimit(.minutes(4)), arguments: SSHDStart.allCases)
  func aGateOverIPv6LeavesToo(_ start: SSHDStart) async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit, start)
    defer { phone.stop() }
    let gate = try await phone.open(.typing, at: "::1")
    _ = try await phone.waits(Self.untilArmed)
    #expect(gate.process.isRunning)
    gate.client.freeze()
    #expect(
      try await phone.waits(Self.limit + 5 * Self.look) { !gate.process.isRunning }, "the gate over ::1 still waits")
  }

  @Test(.timeLimit(.minutes(6)))
  func aGateReachedAtAnyAddressOfThisMacLeavesToo() async throws {
    var phones: [BeatingPhone] = []
    defer { for phone in phones { phone.stop() } }
    var gates: [(way: String, gate: BeatingPhone.Gate)] = []
    for address in await OwnAddress.here() {
      for start in SSHDStart.allCases where start == .isHandedTheConnection || address.allowsListeningSSHD {
        let phone = try await BeatingPhone.start(limit: Self.limit, start, at: address)
        phones.append(phone)
        gates.append(("\(address.name), \(start)", try await phone.open(.typing, at: address.client)))
      }
    }
    let phone = try #require(phones.first)
    _ = try await phone.waits(Self.untilArmed)
    for (way, gate) in gates {
      #expect(gate.process.isRunning, "\(way): left although its phone beats")
      gate.client.freeze()
    }
    _ = try await phone.waits(Self.limit + 5 * Self.look) { !gates.contains { $0.gate.process.isRunning } }
    for (way, gate) in gates { #expect(!gate.process.isRunning, "\(way): still waits") }
  }

  @Test(.timeLimit(.minutes(4)), arguments: SSHDStart.allCases)
  func aMessageSentJustBeforeThePhoneVanishedIsTypedAndItsGateLeavesAfterwards(_ start: SSHDStart) async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit, start)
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

  @Test(.timeLimit(.minutes(5)), arguments: SSHDStart.allCases)
  func aGateThatLeftBecauseOfTheSilenceLeavesTheSameTraceAsOneWhoseAppClosed(_ start: SSHDStart) async throws {
    let closed = try await BeatingPhone.start(limit: Self.limit, start)
    defer { closed.stop() }
    let gate = try await closed.open(.typing)
    try gate.client.closeInput()
    #expect(await gate.client.exitStatus() == 0)

    let silent = try await BeatingPhone.start(limit: Self.limit, start)
    defer { silent.stop() }
    let port = try await leavesInSilence(silent)
    #expect(try silent.trace() == closed.trace())

    let ports = [port, String(silent.server.port)]
    for (file, words) in silent.wordsOfFiles() {
      let name = file.lastPathComponent
      #expect(words.isDisjoint(with: ports), "a port is in \(name)")
      #expect(words.contains("127.0.0.1") == (name == "device-log.ndjson"), "an address is in \(name)")
    }
    for question in silent.kage.heard.value.compactMap({ String(bytes: $0, encoding: .utf8) }) {
      #expect(BeatingPhone.numbers(in: question).isDisjoint(with: ports + ["127.0.0.1"]), "Kage was told \(question)")
    }
  }

  /// Returns the port of the phone's end.
  private func leavesInSilence(_ phone: BeatingPhone) async throws -> String {
    let gate = try await phone.open(.typing)
    let port = try await phone.port(gate)
    _ = try await phone.waits(Self.untilArmed)
    gate.client.freeze()
    let hasLeft = try await phone.waits(Self.limit + 5 * Self.look) { !gate.process.isRunning }
    try #require(hasLeft, "the gate still waits")
    let servers = phone.processes("sshd")
    #expect(phone.processes("gate").isEmpty, "the gate's file is still there")
    #expect(servers.count == 1 && servers.allSatisfy(\.isRunning), "the sshd or its file is gone")
    gate.client.goOn()
    #expect(await gate.client.exitStatus() == 0)
    #expect(gate.client.errorText.isEmpty)
    return port
  }

  @Test(.timeLimit(.minutes(5)), arguments: SSHDStart.allCases)
  func severalGatesOfOneConnectionAllLeave(_ start: SSHDStart) async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit, start)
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

  @Test(.timeLimit(.minutes(5)), arguments: SSHDStart.allCases)
  func anIdlePhoneThatOnlyBeatsKeepsEveryGateAlsoWithShortSilences(_ start: SSHDStart) async throws {
    let phone = try await BeatingPhone.start(limit: Self.limit, start)
    defer { phone.stop() }
    var gates: [WaitingGate: BeatingPhone.Gate] = [:]
    for kind in WaitingGate.allCases { gates[kind] = try await phone.open(kind) }
    let all = Array(gates.values)
    let watch = BeatWatch(all)
    defer { watch.stop() }
    _ = try await phone.waits(2 * Self.limit + 2 * Self.look)
    for _ in 0..<3 {
      for gate in all { gate.client.freeze() }
      _ = try await phone.waits(Self.limit / 2)
      for gate in all { gate.client.goOn() }
      _ = try await phone.waits(2 * Self.look)
    }
    watch.stop()
    for gate in all {
      let silence = watch.longestSilence(of: gate.kind)
      try #require(
        silence < Double(Self.limit), "the client itself was silent for \(silence) s: \(watch.times(of: gate.kind))")
    }
    for gate in all where !gate.process.isRunning {
      let status = await gate.client.exitStatus()
      Issue.record(
        "\(gate.kind) left with \(status ?? -1), \(watch.times(of: gate.kind)): \(gate.client.errorText)")
    }
    guard all.allSatisfy(\.process.isRunning) else { return }
    try await everyGateStillAnswers(gates, phone)
  }

  private func everyGateStillAnswers(_ gates: [WaitingGate: BeatingPhone.Gate], _ phone: BeatingPhone) async throws {
    let clients = gates.mapValues(\.client)
    let say = try #require(clients[.answeredMessage])
    #expect(try await phone.isAnswered("another made-up message", say))
    let chats = [try #require(clients[.chat]), try #require(clients[.startingChat])]
    let file = try FileHandle(forWritingTo: phone.conversation)
    try file.seekToEnd()
    try file.write(contentsOf: ClaudeRow.says("a later answer"))
    try file.close()
    for chat in chats { #expect(await chat.waits(for: "a later answer")) }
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
