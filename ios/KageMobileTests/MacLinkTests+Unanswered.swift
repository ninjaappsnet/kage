import Foundation
import NIOCore
import Testing

@testable import KageMobileKit

extension MacLinkTests {
  private static let printing = "supa-0d0f7a52-3f0c-4a55-8d4f-9f3f6a1f7c11"
  private static let another = "supa-7c1f5e08-91b6-4c57-b0a5-2d6e8f4b3a90"
  private static let closingATab = DeviceGateRequest.closeTab(worktreeID: "/app", tabID: UUID())
  private static let unanswered: TimeAmount = .seconds(4)

  private static func gate(hanging: String) -> String {
    """
    case "$SSH_ORIGINAL_COMMAND" in
    *\(printing)*) printf '\\001'; while :; do echo printed; sleep 0.1; done ;;
    esac
    \(hanging)
    """
  }

  @Test(.timeLimit(.minutes(1)))
  func aSessionThatNeverOpensIsGivenUpHoweverMuchAnotherPrints() async throws {
    let link = try await ScriptedTypingGate().open(Self.gate(hanging: "exec sleep 60"), unanswered: Self.unanswered)
    let printing = try await link.type(Self.printing)
    let opening = ImageSendTests.boundedTask { try await link.type(Self.another) }
    await #expect(throws: KageSSHError.noAnswer) { _ = try await opening.value }
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func anActionTheMacNeverAnswersIsGivenUpHoweverMuchASessionPrints() async throws {
    let link = try await ScriptedTypingGate().open(Self.gate(hanging: "exec sleep 60"), unanswered: Self.unanswered)
    let printing = try await link.type(Self.printing)
    let acting = ImageSendTests.boundedTask { try await link.run(Self.closingATab, .whileConnected) }
    await #expect(throws: KageSSHError.noAnswer) { _ = try await acting.value }
    printing.close()
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func anActionThatKeepsAnsweringIsNotGivenUp() async throws {
    let link = try await ScriptedTypingGate().open(
      "for part in 1 2 3 4; do sleep 2; echo $part; done", unanswered: Self.unanswered)
    #expect(try await link.run(Self.closingATab, .whileConnected).output == Data("1\n2\n3\n4\n".utf8))
    await link.close()
  }

  @Test(.timeLimit(.minutes(1)))
  func aSnapshotIsAwaitedForAsLongAsAnythingArrives() async throws {
    let link = try await ScriptedTypingGate().open(
      Self.gate(hanging: "sleep 8; echo projects"), unanswered: Self.unanswered)
    let printing = try await link.type(Self.printing)
    #expect(try await link.run(.snapshot, .whileConnected).output == Data("projects\n".utf8))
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
      printf '\\001'
      sleep 8; : >\(wasQuiet.path)
      head -c 1 >\(received.path); : >\(hasReceived.path)
      """, unanswered: Self.unanswered)
    let attachment = try await link.type(Self.another)
    #expect(await gate.exists(wasQuiet))
    #expect(attachment.write(Data("a".utf8)))
    #expect(await gate.exists(hasReceived))
    #expect(FileManager.default.contents(atPath: received.path) == Data("a".utf8))
    attachment.close()
    await link.close()
  }
}
