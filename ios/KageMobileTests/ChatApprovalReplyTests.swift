import Foundation
import Testing

@testable import KageMobileKit

/// What the app says to a word Kage replies with since plans can be approved, and what the app of build 5 made of it.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatApprovalReplyTests {
  private typealias Samples = AnswerSamples

  /// The replies build 5 knows, copied from tag v2.8.0.
  private enum BuildFiveReply: String, Codable { case sent, other, closed, refused, changed }

  private static func reply(_ word: String) -> Result<KageSSHOutput, any Error> {
    .success(KageSSHOutput(exitStatus: 0, output: Data(#"{"reply":"\#(word)"}\#n"#.utf8)))
  }

  private static func sent() async throws -> ChatAnswerPhone {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    return phone
  }

  @Test func anotherModeMeansThatNothingWasSent() async throws {
    let phone = try await Self.sent()
    await phone.answer(Self.reply("otherMode"))
    #expect(phone.says == .otherMode)
    #expect(phone.says?.words == "This answer doesn't fit the question. Nothing was sent.")
  }

  @Test func alsoAfterAFirstTryThatGotLost() async throws {
    let phone = try await Self.sent()
    await phone.answer(.failure(KageSSHError.closed))
    #expect(phone.says == .unknown)
    await phone.send(.sendAgainTapped(try #require(phone.answers.taps.first?.id)))
    await phone.chat.acceptTyping()
    await phone.answer(Self.reply("otherMode"))
    #expect(phone.says == .otherMode, "Kage says so only while the request is open")
  }

  /// Build 5 reads a reply with `try?` and says of one it can't read that it isn't known, as the app does today.
  @Test func aReplyAnAppDoesNotKnowIsNeverTakenForSent() async throws {
    let words = ["sent", "other", "closed", "refused", "changed"]
    #expect(words.allSatisfy { BuildFiveReply(rawValue: $0) != nil })
    #expect(BuildFiveReply(rawValue: ClaudeAnswerReply.otherMode.rawValue) == nil)
    let phone = try await Self.sent()
    await phone.answer(Self.reply("aWordOfALaterKage"))
    #expect(phone.says == .unknown)
  }
}
