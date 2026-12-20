import Darwin
import Foundation
import Testing

@testable import supacode

/// The whole way over SSH: a key of a paired device, sshd, the forced command and the real gate.
@MainActor
@Suite(.serialized)
struct DeviceNamedVideoSSHTests {
  private struct Phone {
    let server: DeviceGateSSHServer
    let claude: FakeClaude
    let named: DeviceGateStream
    let conversation: String

    var host: DeviceGateHost { server.host }

    func stop() {
      named.stop()
      server.stop()
    }

    func makeVideo(_ name: String, _ data: Data) throws -> String {
      let path = try host.makeFile(name, "")
      try data.write(to: URL(filePath: path))
      return path
    }

    func names(_ path: String) throws -> DeviceNamedFile {
      try claude.write(ClaudeRow.says("`\(path)`"), to: FakeClaude.first)
      return DeviceNamedFile(conversation: conversation, entry: claude.lastEntry(), path: path)
    }
  }

  private func phone(_ access: DeviceAccess = .view) async throws -> Phone {
    let server = try await DeviceGateSSHServer.start()
    let claude = try await FakeClaude.start(in: server.host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.user("made-up question"), to: FakeClaude.first)
    server.host.lists(claude.pid)
    let streams = try ["kage1 chat \(DeviceGateHost.session)", DeviceGateHost.namedCommand].map { command in
      try DeviceGateStream(
        DeviceGateSSHServer.ssh, server.arguments(access, ["-T"]) + ["127.0.0.1", command],
        environment: server.host.processEnvironment(), lifetime: 120)
    }
    defer { streams[0].stop() }
    #expect(await streams[0].waits(for: "}\n"))
    let conversation = try #require(streams[0].frames.first?.page?.conversation)
    return Phone(server: server, claude: claude, named: streams[1], conversation: conversation)
  }

  @Test(.timeLimit(.minutes(3)), arguments: DeviceAccess.allCases)
  func aVideoClaudeNamesArrivesInPieces(_ access: DeviceAccess) async throws {
    let phone = try await phone(access)
    defer { phone.stop() }
    let video = NamedFilesSetup.bytes((1 << 20) + 5000)
    let file = try phone.names(try phone.makeVideo("made/clip.mp4", video))
    let first = try #require(try await phone.named.piece(file)?.piece)
    #expect(first.data == video.prefix(1 << 20) && first.size == Int64(video.count))
    let rest = try #require(try await phone.named.piece(file, from: 1 << 20, of: first.version)?.piece)
    #expect(rest.data == video.dropFirst(1 << 20) && rest.offset == 1 << 20)
    #expect(try await phone.named.piece(file, from: Int64(video.count), of: first.version)?.piece == nil)
    try phone.named.closeInput()
    #expect(await phone.named.exitStatus() == 0)
  }

  @Test(.timeLimit(.minutes(3)))
  func thePlayingEndsWhenTheFileOrTheConversationIsAnotherOrClaudeEnded() async throws {
    let phone = try await phone()
    defer { phone.stop() }
    let path = try phone.makeVideo("made/clip.mov", Data("first".utf8))
    let file = try phone.names(path)
    let version = try #require(try await phone.named.piece(file, maxBytes: 2)?.piece).version
    try #require(rename(try phone.makeVideo("made/next.mov", Data("other".utf8)), path) == 0)
    let changed = try await phone.named.piece(file, from: 2, of: version)
    #expect(changed?.error == .fileChanged && changed?.piece == nil)

    let again = try #require(try await phone.named.piece(file, maxBytes: 2)?.piece).version
    try phone.claude.write(ClaudeRow.user("after a clear"), to: FakeClaude.second)
    try phone.claude.isIn(FakeClaude.second)
    #expect(try await phone.named.piece(file, from: 2, of: again)?.error == DeviceNamedFiles.otherConversation)
    try phone.claude.isIn(FakeClaude.first)
    #expect(try await phone.named.piece(file, from: 2, of: again)?.piece?.data == Data("her".utf8))
    phone.claude.end()
    #expect(try await phone.host.eventually { ProcessIdentity.of(phone.claude.pid) == nil })
    let ended = try await phone.named.piece(file, from: 2, of: again)
    #expect(ended?.error?.message == DeviceGateRefusal.unknownTarget.message && ended?.piece == nil)
    #expect(try phone.host.logEntries().count { $0.event == .refused && $0.action == "named read" } == 3)
  }

  @Test(.timeLimit(.minutes(3)))
  func noPieceComesFromAClosedPlaceOrFromWhatClaudeDoesNotName() async throws {
    let phone = try await phone()
    defer { phone.stop() }
    let secret = Data("SECRET".utf8)
    let named = try phone.names(try phone.makeVideo("made/clip.mov", Data("open".utf8)))
    var other = named
    other.path = try phone.makeVideo("made/other.mov", secret)
    #expect(try await phone.named.piece(other)?.error == DeviceNamedFiles.notNamed)
    for name in ["h/Library/a.mov", "h/.ssh/a.mov", "h/.claude/projects/-a/a.mov", "made/credentials.mov"] {
      let file = try phone.names(try phone.makeVideo(name, secret))
      #expect(try await phone.named.piece(file)?.error == DeviceNamedFiles.closed, "\(name)")
    }
    let link = phone.host.root.appending(path: "made/link.mov").path(percentEncoded: false)
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "../h/Library/a.mov")
    #expect(try await phone.named.piece(try phone.names(link))?.error == DeviceNamedFiles.closed)
    #expect(try await phone.named.piece(named)?.piece?.data == Data("open".utf8))
    let read = "\(String(bytes: phone.named.bytes, encoding: .utf8) ?? "")"
    #expect(!read.contains(secret.base64EncodedString()))
  }
}
