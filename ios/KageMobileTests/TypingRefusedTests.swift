import Foundation
import NIOCore
import Testing

@testable import KageMobileKit

@Suite(.serialized)
struct TypingRefusedTests {
  private static let size = TerminalSize(rows: 24, columns: 80)
  private static let session = "supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33"
  static let viewOnly = SessionWatchProblem.refused(
    exitStatus: 77, reason: DeviceGateRefusal.needsTypingKey.message)
  private static let noSuchSession = SessionWatchProblem.refused(
    exitStatus: 77, reason: DeviceGateRefusal.unknownTarget.message)

  enum ViewKey: CaseIterable {
    case asPaired
    case withATerminal
  }

  @Test(.timeLimit(.minutes(2)), arguments: ViewKey.allCases)
  func aDeviceThatMayOnlyViewIsToldSoAndSendsNothing(key: ViewKey) async throws {
    let session = try await LiveSession(writing: [Data("question?".utf8)])
    defer { session.removeTab() }
    let phone = try await PairedPhone.paired()
    let gate = try ScriptedTypingGate()
    let link =
      switch key {
      case .asPaired: try await MacLink.open(phone.mac.endpoint, key: phone.keys.view.signingKey)
      case .withATerminal: try await gate.open("exec \(phone.gateCommand)")
      }
    await #expect(throws: Self.viewOnly) { try await link.attach(session.name, Self.size) }
    #expect(try await link.run(.snapshot).exitStatus == 0, "the refusal took the connection with it")
    await link.close()
    let left = try await session.end()
    #expect(left.input.isEmpty)
    #expect(left.sizes.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func aTypingKeyTheMacRefusesOpensNoConnectionAndWorksOnceTheMacAllowsIt() async throws {
    let session = try await LiveSession()
    defer { session.removeTab() }
    let phone = try await PairedPhone.paired()
    let gate = try ScriptedTypingGate()
    let link = try await gate.open("true")
    await link.close()
    try gate.mac.revoke(gate.key.publicKey)
    await #expect(throws: KageSSHError.notAccepted) {
      _ = try await MacLink.open(phone.mac.endpoint, key: .init(p256Key: gate.key))
    }
    let allowed = try await gate.open("exec \(phone.gateCommand.replacing("--access view", with: "--access typing"))")
    let attachment = try await allowed.attach(session.name, Self.size)
    #expect(attachment.write(Data("1".utf8)))
    #expect(await session.hasReceived(Data("1".utf8)))
    await allowed.close()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(2)))
  func aSessionThatHasEndedOrThatKageDoesNotListIsRefusedAndNotStarted() async throws {
    let link = try await PairedPhone.paired().typingLink()
    let ended = try await LiveSession()
    defer { ended.removeTab() }
    try await ended.end()
    let unlisted = try await LiveSession()
    unlisted.removeTab()
    for session in [ended, unlisted] {
      await #expect(throws: Self.noSuchSession) { try await link.attach(session.name, Self.size) }
    }
    let socket = try KageE2E().folder.appending(path: "z/\(ended.name)")
    #expect(!FileManager.default.fileExists(atPath: socket.path))
    #expect(try await unlisted.end().input.isEmpty)
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["", "This key can only view.\r\n", "Kage isn't running on this Mac."])
  func aSessionOpensWhateverItsScreenSaysAndAlsoWhenItSaysNothing(screen: String) async throws {
    let session = try await LiveSession(writing: screen.isEmpty ? [] : [Data(screen.utf8)])
    defer { session.removeTab() }
    let link = try await PairedPhone.paired().typingLink()
    let attachment = try await link.attach(session.name, Self.size)
    #expect(attachment.write(Data("1".utf8)))
    #expect(await session.hasReceived(Data("1".utf8)))
    await link.close()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(2)))
  func anAnswerThatArrivesByteByByteIsReadWhole() async throws {
    let slowly = "slowly() { while [ $# -gt 0 ]; do printf \"$1\"; shift; sleep 0.05; done; }"
    let opens = try ScriptedTypingGate()
    let open = try await opens.open(
      "\(slowly); stty raw -echo; slowly '\\033' '[' 2 J '\\033' '[' H; cat >/dev/null")
    let attachment = try await open.attach(Self.session, Self.size)
    #expect(attachment.write(Data("1".utf8)))
    #expect(opens.requests() == ["kage1 attach \(Self.session)"])
    await open.close()

    let refuses = try ScriptedTypingGate()
    let refused = try await refuses.open("\(slowly); slowly N o ' ' r o o m '\\n' >&2; exit 69")
    await #expect(throws: SessionWatchProblem.refused(exitStatus: 69, reason: "No room")) {
      try await refused.attach(Self.session, Self.size)
    }
    await refused.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anAttachThatStartedAnotherSessionIsNotTakenForTheOneAskedFor() async throws {
    let gate = try ScriptedTypingGate()
    let left = gate.marker()
    let link = try await gate.open(
      "trap '' HUP; stty raw -echo; printf 'session x created\\r\\n\\033[2J\\033[H'; cat >/dev/null; : >\(left.path)"
    )
    await #expect(throws: SessionWatchProblem.unreadable) { try await link.attach(Self.session, Self.size) }
    #expect(await gate.exists(left), "the attach was left running")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacThatDoesNotSayWhetherItAttachedIsGivenUp() async throws {
    let gate = try ScriptedTypingGate()
    let left = gate.marker()
    let link = try await gate.open(
      "trap '' HUP; echo Wait; cat >/dev/null; : >\(left.path)", limits: KageSSH.Limits(command: .seconds(1)))
    await #expect(throws: KageSSHError.noAnswer) { try await link.attach(Self.session, Self.size) }
    #expect(await gate.exists(left), "the attach was left running")
    await link.close()
    await #expect(throws: KageSSHError.closed) { try await link.attach(Self.session, Self.size) }
  }

  @Test(.timeLimit(.minutes(2)))
  func anAttachTheAppGivesUpWhileItOpensIsClosedAndAnsweredAtOnce() async throws {
    let gate = try ScriptedTypingGate()
    let started = gate.marker()
    let left = gate.marker()
    let link = try await gate.open("trap '' HUP; : >\(started.path); cat >/dev/null; : >\(left.path)")
    let attaching = Task { _ = try await link.attach(Self.session, Self.size) }
    #expect(await gate.exists(started))
    attaching.cancel()
    await #expect(throws: CancellationError.self) { try await attaching.value }
    #expect(await gate.exists(left), "the attach was left running")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func theMacIsAskedForATerminalOfTheAppsSize() async throws {
    let gate = try ScriptedTypingGate()
    let sizes = gate.marker()
    let link = try await gate.open(
      "stty size >\(sizes.path); echo $TERM >>\(sizes.path); stty raw -echo; printf '\\033[2J\\033[H'; cat >/dev/null")
    let attachment = try await link.attach(Self.session, TerminalSize(rows: 61, columns: 47))
    #expect((try? String(contentsOf: sizes, encoding: .utf8)) == "61 47\nxterm-256color\n")
    attachment.close()
    await link.close()
  }
}
