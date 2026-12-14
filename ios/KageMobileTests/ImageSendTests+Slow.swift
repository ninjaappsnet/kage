import Foundation
import NIOCore
import Testing

@testable import KageMobileKit

extension ImageSendTests {
  private static let session = "supa-2b6c3f0e-52b5-4b52-9e57-0e6d6a2b9a33"
  private static let another = "supa-5b0d7c52-6a0f-4f5c-8a44-7f0f7a1f0b1e"
  private static let size = TerminalSize(rows: 24, columns: 80)
  private static let takingPhotosAndActions = """
    case "$SSH_ORIGINAL_COMMAND" in *image*) cat >/dev/null; echo /tmp/sent ;; *) echo done ;; esac
    """

  @Test(.timeLimit(.minutes(2)))
  func aMacThatTakesAPhotoWithoutSayingAnythingIsNotTakenForOneThatIsGone() async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      "sleep 10; cat >/dev/null; echo /tmp/sent", options: "restrict", through: relay, sendBuffer: 1 << 20,
      heartbeat: .seconds(2))
    relay.slowDown()
    #expect(try await link.upload(.png, Self.image(of: 1_200_000)) == "/tmp/sent")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacThatIsGoneWhileAPhotoIsSentIsNoticed() async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      "cat >/dev/null; echo /tmp/sent", options: "restrict", through: relay, sendBuffer: 1 << 20,
      heartbeat: .milliseconds(500))
    relay.stall(after: 100_000)
    let sending = Self.boundedTask { try await link.upload(.png, Self.image(of: 4 << 20)) }
    #expect(await relay.waitUntilStalled())
    await #expect(throws: KageSSHError.closed) { try await sending.value }
    relay.resume()
  }

  @Test(.timeLimit(.minutes(2)))
  func aSessionOpenedWhileAPhotoFillsASlowConnectionIsNotGivenUp() async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      """
      case "$SSH_ORIGINAL_COMMAND" in *attach*) printf '\\033[2J\\033[H' ;; esac
      cat >/dev/null; echo /tmp/sent
      """, limits: KageSSH.Limits(command: .seconds(2)), through: relay, sendBuffer: 1 << 20)
    relay.slowDown()
    let sending = Task { try await link.upload(.png, Self.image(of: 1_000_000)) }
    #expect(await FileWatch.until(gate.mac.folder, within: 20) { gate.requests().count == 1 })
    _ = try await link.attach(Self.session, Self.size)
    #expect(try await sending.value == "/tmp/sent")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anActionThatWaitsBehindAPhotoOnASlowConnectionIsNotGivenUp() async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      Self.takingPhotosAndActions, limits: KageSSH.Limits(command: .seconds(2)), through: relay, sendBuffer: 1 << 20)
    relay.slowDown()
    let sending = Task { try await link.upload(.png, Self.image(of: 1_000_000)) }
    #expect(await FileWatch.until(gate.mac.folder, within: 20) { gate.requests().count == 1 })
    #expect(try await link.run(.snapshot).output == Data("done\n".utf8))
    #expect(try await sending.value == "/tmp/sent")
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anActionBehindAPhotoTheMacStopsTakingIsGivenUp() async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      Self.takingPhotosAndActions, limits: KageSSH.Limits(command: .seconds(2)), through: relay, sendBuffer: 1 << 20,
      heartbeat: .seconds(60))
    relay.stall(after: 300_000)
    let sending = Self.boundedTask { try await link.upload(.png, Self.image(of: 4 << 20)) }
    #expect(await relay.waitUntilStalled())
    let acting = Self.boundedTask { try await link.run(.snapshot) }
    await #expect(throws: KageSSHError.noAnswer) { try await acting.value }
    await #expect(throws: KageSSHError.noAnswer) { try await sending.value }
    relay.resume()
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func anAnswerThatWaitsBehindASessionsOutputOnASlowConnectionIsAwaited() async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      """
      case "$SSH_ORIGINAL_COMMAND" in
      *\(Self.session)*) printf '\\033[2J\\033[H'; exec yes 'a long line the session prints again and again' ;;
      *attach*) printf '\\033[2J\\033[H' ;;
      esac
      cat >/dev/null; echo /tmp/sent
      """, limits: KageSSH.Limits(command: .seconds(2)), through: relay)
    let printing = try await link.attach(Self.session, Self.size)
    relay.slowDownTheMac()
    #expect(try await link.upload(.png, Self.image(of: 8)) == "/tmp/sent")
    _ = try await link.attach(Self.another, Self.size)
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func aPhotoThatWaitsLongForItsTurnIsNotGivenUpOnceItIsSent() async throws {
    let gate = try ScriptedTypingGate()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      """
      case "$SSH_ORIGINAL_COMMAND" in
      *attach*) printf '\\033[2J\\033[H'; exec yes 'a long line the session prints again and again' ;;
      esac
      cat >/dev/null; echo /tmp/sent
      """, limits: KageSSH.Limits(command: .seconds(2)), through: relay, sendBuffer: 16_384)
    let printing = try await link.attach(Self.session, Self.size)
    relay.slowDownTheMac()
    relay.slowDown()
    #expect(try await link.upload(.png, Self.image(of: 500_000)) == "/tmp/sent")
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func aPhotoTheMacStopsTakingIsGivenUpHoweverMuchASessionPrints() async throws {
    let gate = try ScriptedTypingGate()
    let link = try await gate.open(
      """
      case "$SSH_ORIGINAL_COMMAND" in
      *attach*) printf '\\033[2J\\033[H'; while :; do echo printed; sleep 0.1; done ;;
      esac
      exec sleep 60
      """, limits: KageSSH.Limits(command: .seconds(2)))
    let printing = try await link.attach(Self.session, Self.size)
    let sending = Self.boundedTask { try await link.upload(.png, Self.image(of: 8 << 20)) }
    await #expect(throws: KageSSHError.noAnswer) { try await sending.value }
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func aPhotoTheMacTakesButNeverAnswersIsGivenUpHoweverMuchASessionPrints() async throws {
    #expect(MacLink.longestUnanswered == .minutes(3))
    let gate = try ScriptedTypingGate()
    let link = try await gate.open(
      """
      case "$SSH_ORIGINAL_COMMAND" in
      *attach*) printf '\\033[2J\\033[H'; while :; do echo printed; sleep 0.1; done ;;
      esac
      cat >/dev/null; exec sleep 60
      """, unanswered: .seconds(4))
    let printing = try await link.attach(Self.session, Self.size)
    let sending = Self.boundedTask { try await link.upload(.png, Self.image(of: 100_000)) }
    await #expect(throws: KageSSHError.noAnswer) { try await sending.value }
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(2)))
  func aKeyTypedWhileAPhotoIsSentOverASlowConnectionArrivesSoon() async throws {
    let gate = try ScriptedTypingGate()
    let received = gate.marker()
    let relay = try StallingRelay(to: gate.mac.port)
    let link = try await gate.open(
      """
      case "$SSH_ORIGINAL_COMMAND" in
      *attach*) stty raw -echo; printf '\\033[2J\\033[H'; exec cat >\(received.path) ;;
      esac
      cat >/dev/null; echo /tmp/sent
      """, through: relay, sendBuffer: nil)
    let attachment = try await link.attach(Self.session, Self.size)
    relay.slowDown()
    let sending = Task { try await link.upload(.png, Self.image(of: 2 << 20)) }
    #expect(await FileWatch.until(gate.mac.folder, within: 20) { gate.requests().count == 2 })
    for key in "abc".utf8 {
      let before = FileManager.default.contents(atPath: received.path)?.count ?? 0
      let pressed = ContinuousClock.now
      #expect(attachment.write(Data([key])))
      let hasArrived = await FileWatch.until(received, within: 20) {
        FileManager.default.contents(atPath: received.path)?.count == before + 1
      }
      #expect(hasArrived)
      #expect(ContinuousClock.now - pressed < .seconds(2), "the key waited \(ContinuousClock.now - pressed)")
    }
    sending.cancel()
    await link.close()
  }
}
