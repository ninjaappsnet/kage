import Foundation
import Testing

@testable import KageMobileKit

extension ChatSendFlowTests {
  @Test(.timeLimit(.minutes(2)))
  func aMessageWithdrawnBeforeTheGateOpenedPutsNoKeyIntoClaudesPrompt() async throws {
    let gate = try ScriptedTypingGate()
    let (asked, goOn) = (gate.marker(), gate.marker())
    let command = try await PairedPhone.paired().gateCommand.replacing("--access view", with: "--access typing")
    let link = try await gate.open(
      """
      touch \(asked.path)
      while [ ! -e \(goOn.path) ]; do sleep 0.05; done
      exec \(command)
      """)
    let claude = try await TalkingClaude()
    let permit = SendPermit()
    let sending = Task { try await link.say(claude.session, claude.message("Not this one"), permit) }
    #expect(await gate.exists(asked))
    permit.withdraw()
    try Data().write(to: goOn)
    await #expect(throws: CancellationError.self) { try await sending.value }

    let untouched = try await TalkingClaude()
    for next in [claude, untouched] {
      let message = next.message("This one")
      let answer = try await link.say(next.session, message, SendPermit())
      #expect(try DeviceSayWire.frame(answer.output) == .answered(id: message.id, outcome: .typedAndReturned))
      #expect(next.messages == ["This one"])
    }
    #expect(claude.typed == untouched.typed, "the withdrawn message left keys or a mark")
    await link.close()
    try await claude.end()
    try await untouched.end()
  }
}

extension TalkingClaude {
  fileprivate func message(_ text: String) -> DeviceSayMessage {
    DeviceSayMessage(id: UUID(), conversation: conversation, text: text)
  }
}
