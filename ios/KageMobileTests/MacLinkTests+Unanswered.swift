import Foundation
import NIOCore
import Testing

@testable import KageMobileKit

extension MacLinkTests {
  private static let printing = "supa-0d0f7a52-3f0c-4a55-8d4f-9f3f6a1f7c11"
  private static let another = "supa-7c1f5e08-91b6-4c57-b0a5-2d6e8f4b3a90"
  private static let size = TerminalSize(rows: 24, columns: 80)
  private static let closingATab = DeviceGateRequest.closeTab(worktreeID: "/app", tabID: UUID())
  private static let unanswered: TimeAmount = .seconds(4)

  private static func gate(hanging: String) -> String {
    """
    case "$SSH_ORIGINAL_COMMAND" in
    *\(printing)*) printf '\\033[2J\\033[H'; while :; do echo printed; sleep 0.1; done ;;
    esac
    \(hanging)
    """
  }

  @Test(.timeLimit(.minutes(1)))
  func aSessionThatNeverOpensIsGivenUpHoweverMuchAnotherPrints() async throws {
    let link = try await ScriptedTypingGate().open(Self.gate(hanging: "exec sleep 60"), unanswered: Self.unanswered)
    let printing = try await link.attach(Self.printing, Self.size)
    let opening = ImageSendTests.boundedTask { try await link.attach(Self.another, Self.size) }
    await #expect(throws: KageSSHError.noAnswer) { _ = try await opening.value }
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func anActionTheMacNeverAnswersIsGivenUpHoweverMuchASessionPrints() async throws {
    let link = try await ScriptedTypingGate().open(Self.gate(hanging: "exec sleep 60"), unanswered: Self.unanswered)
    let printing = try await link.attach(Self.printing, Self.size)
    let acting = ImageSendTests.boundedTask { try await link.run(Self.closingATab) }
    await #expect(throws: KageSSHError.noAnswer) { _ = try await acting.value }
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func anActionThatKeepsAnsweringIsNotGivenUp() async throws {
    let link = try await ScriptedTypingGate().open(
      "for part in 1 2 3 4; do sleep 2; echo $part; done", unanswered: Self.unanswered)
    #expect(try await link.run(Self.closingATab).output == Data("1\n2\n3\n4\n".utf8))
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aSnapshotIsAwaitedForAsLongAsAnythingArrives() async throws {
    let link = try await ScriptedTypingGate().open(
      Self.gate(hanging: "sleep 8; echo projects"), unanswered: Self.unanswered)
    let printing = try await link.attach(Self.printing, Self.size)
    #expect(try await link.run(.snapshot).output == Data("projects\n".utf8))
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func anOpenSessionThatStaysQuietNeverEnds() async throws {
    let gate = try ScriptedTypingGate()
    let wasQuiet = gate.marker()
    let received = gate.marker()
    let hasReceived = gate.marker()
    let link = try await gate.open(
      """
      stty raw -echo; printf '\\033[2J\\033[H'
      sleep 8; : >\(wasQuiet.path)
      head -c 1 >\(received.path); : >\(hasReceived.path)
      """, unanswered: Self.unanswered)
    let attachment = try await link.attach(Self.another, Self.size)
    #expect(await gate.exists(wasQuiet))
    #expect(attachment.write(Data("a".utf8)))
    #expect(await gate.exists(hasReceived))
    #expect(FileManager.default.contents(atPath: received.path) == Data("a".utf8))
    attachment.close()
    await link.close()
  }
}
