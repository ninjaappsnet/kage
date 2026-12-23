import Foundation
import Testing

@testable import KageMobileKit

/// What build 3 of the app has: its decoder and the bytes its Kage wrote, both recorded from commit 70fb9d35.
private enum BuildThree {
  struct Question: Codable, Equatable {
    struct Option: Codable, Equatable {
      var label: String
      var description: String
    }
    var text: String
    var header: String
    var options: [Option]
    var allowsSeveral: Bool
  }
  struct Request: Codable, Equatable {
    var id: UUID
    var questions: [Question]
  }
  struct Waiting: Codable, Equatable {
    enum Kind: String, Codable { case question, permission, other }
    var kind: Kind
    var words: String?
  }
  struct List: Codable, Equatable {
    var requests: [Request] = []
    var waiting: Waiting?
  }
  struct Choice: Codable, Equatable {
    var labels: [String] = []
    var own: String?
  }
  struct Answer: Codable, Equatable {
    var request: UUID
    var tap: UUID
    var choices: [Choice]
  }

  static let id = UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")!
  static let tap = UUID(uuidString: "BBBBBBBB-0000-4000-8000-000000000001")!
  static let colour = Question(
    text: "Which colour?", header: "Colour",
    options: [.init(label: "Red", description: "Like a post box"), .init(label: "Blue", description: "Like the sea")],
    allowsSeveral: false)

  static let question = #"""
    {"requests":[{"id":"AAAAAAAA-0000-4000-8000-000000000001","questions":[{"allowsSeveral":false,"options":\#
    [{"description":"Like a post box","label":"Red"},{"label":"Blue","description":"Like the sea"}],\#
    "header":"Colour","text":"Which colour?"}]}]}
    """#
  static let permission = #"{"waiting":{"kind":"permission","words":"Bash: ls"},"requests":[]}"#
  static let answer = #"""
    {"request":"AAAAAAAA-0000-4000-8000-000000000001","choices":[{"labels":["Red"]}],\#
    "tap":"BBBBBBBB-0000-4000-8000-000000000001"}
    """#

  static func list(_ line: Data) throws -> List { try JSONDecoder().decode(List.self, from: line) }
}

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatAllowOldAppTests {
  private typealias Samples = AnswerSamples

  private static let waiting = ClaudeWaiting(kind: .permission, words: "Bash: ls")

  @Test func buildThreeReadsTheListsOfThisKage() throws {
    let question = ClaudeRequestList(requests: [Samples.request(1, Samples.colour)])
    #expect(
      try BuildThree.list(DeviceClaudeRequestsWire.line(question))
        == BuildThree.List(requests: [BuildThree.Request(id: BuildThree.id, questions: [BuildThree.colour])]))
    let permission = ClaudeRequestList(waiting: Self.waiting)
    #expect(
      try BuildThree.list(DeviceClaudeRequestsWire.line(permission))
        == BuildThree.List(waiting: BuildThree.Waiting(kind: .permission, words: "Bash: ls")))
  }

  @Test func buildThreeCannotReadAListThatHoldsACommand() throws {
    let line = try DeviceClaudeRequestsWire.line(ClaudeRequestList(requests: [AllowSamples.request(1)]))
    #expect(throws: DecodingError.self) { try BuildThree.list(line) }
  }

  @Test func theAnswerOfBuildThreeIsReadAsItWasMeant() throws {
    let answer = try DeviceClaudeRequestsWire.answer(Data(BuildThree.answer.utf8))
    #expect(
      answer
        == ClaudeRequestAnswer(
          request: BuildThree.id, tap: BuildThree.tap, choices: [ClaudeChoice(labels: ["Red"])]))
    #expect(answer.decision == nil)
  }

  @Test func theListsOfAKageFromBeforeAreReadAsTheyWereMeant() throws {
    #expect(
      try DeviceClaudeRequestsWire.list(Data(BuildThree.question.utf8))
        == ClaudeRequestList(requests: [Samples.request(1, Samples.colour)]))
    #expect(
      try DeviceClaudeRequestsWire.list(Data(BuildThree.permission.utf8)) == ClaudeRequestList(waiting: Self.waiting))
  }

  @Test func withAKageFromBeforeTheAppAsksForNoCommandsAndShowsAPermissionAsItDid() async throws {
    let phone = try await ChatAnswerPhone.arrived(listsCommands: nil)
    #expect(phone.studio.requests.map(\.listsCommands) == [false])
    await phone.list([], waiting: Self.waiting)
    #expect(phone.card == nil)
    #expect(phone.answers.waiting(in: phone.tab) == Self.waiting)
    await phone.list([Samples.request(1, Samples.colour)])
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    #expect(phone.sent.map(\.choices) == [[ClaudeChoice(labels: ["Red"])]])
  }

  @Test(.timeLimit(.minutes(1))) func aPermissionWithoutARequestIsDrawnWithTheTerminalAndNoDecision() async throws {
    let card = try await ShownCard()
    try await card.list([], waiting: Self.waiting)
    for text in ["Claude asks for permission in the terminal.", "Bash: ls", "Open Terminal"] {
      #expect(await card.shows(text), "\(card.reader.labels)")
    }
    #expect(card.reader.element("Allow Once") == nil && card.reader.element("Don't Allow") == nil)
  }
}
