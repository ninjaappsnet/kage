import Foundation
import Testing

@testable import KageMobileKit

/// What the first app and Kage with commands wrote and could read, recorded from commit 5de978e4.
private enum CommandsApp {
  struct Command: Decodable {
    var text: String
    var folder: String
  }

  struct Request: Decodable {
    private enum CodingKeys: CodingKey {
      case id
      case questions
      case command
    }

    init(from decoder: any Decoder) throws {
      let values = try decoder.container(keyedBy: CodingKeys.self)
      _ = try values.decode(UUID.self, forKey: .id)
      guard values.contains(.command) else {
        _ = try values.decode([BuildThree.Question].self, forKey: .questions)
        return
      }
      _ = try values.decode(Command.self, forKey: .command)
    }
  }

  struct List: Decodable { var requests: [Request] }
  struct Reply: Decodable {
    enum Word: String, Decodable { case sent, other, closed, refused }
    var reply: Word
  }

  static let command = #"""
    {"requests":[{"command":{"folder":"\/Users\/someone\/project","description":"List files","timeLimit":120000,\#
    "text":"ls -l","runsInBackground":false},"id":"AAAAAAAA-0000-4000-8000-000000000001"}]}
    """#
  static let permission = #"{"requests":[],"waiting":{"words":"Edit: list.txt","kind":"permission"}}"#
  static let deny = #"""
    {"words":"Use make instead.","decision":"deny","request":"AAAAAAAA-0000-4000-8000-000000000001",\#
    "tap":"BBBBBBBB-0000-4000-8000-000000000001"}
    """#
}

/// What the app of build 4 reads of a list without a card, copied from tag v2.7.0 (5123eb4c), and what Kage 2.7.0
/// wrote, printed by its own code.
private enum BuildFour {
  struct Waiting: Codable, Equatable {
    enum Kind: String, Codable { case question, permission, other }
    var kind: Kind
    var words: String?
  }

  struct List: Decodable { var waiting: Waiting? }

  static let permission = #"{"requests":[],"waiting":{"words":"approve Write a.txt","kind":"permission"}}"#
  static let asks = "kage1 requests supa-1 commands changes"
}

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatChangeOldAppTests {
  private static let request = UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")!
  private static let tap = UUID(uuidString: "BBBBBBBB-0000-4000-8000-000000000001")!

  @Test func withAKageThatKnowsOnlyCommandsTheAppDoesWhatItDid() async throws {
    let phone = try await ChatAnswerPhone.arrived(listsCommands: true, listsChanges: nil, tellsReasons: nil)
    #expect(phone.studio.requests.map { [$0.listsCommands, $0.listsChanges] } == [[true, false]])
    let waiting = try DeviceClaudeRequestsWire.list(Data(CommandsApp.permission.utf8))
    await phone.list(waiting.requests, waiting: waiting.waiting)
    #expect(phone.card == nil)
    #expect(phone.answers.waiting(in: phone.tab) == ClaudeWaiting(kind: .permission, words: "Edit: list.txt"))
    await phone.list(try DeviceClaudeRequestsWire.list(Data(CommandsApp.command.utf8)).requests)
    #expect(
      phone.card?.request
        == ClaudeRequest(
          id: Self.request,
          command: ClaudeCommand(
            text: "ls -l", folder: "/Users/someone/project", description: "List files", timeLimit: 120_000,
            runsInBackground: false)))
    await phone.settleWhole()
    await phone.tapAllow()
    #expect(phone.decisions == [.allow])
    await phone.reply(.sent)
    #expect(phone.says?.words == "Sent to Claude")
  }

  @Test func withKageTwoSevenTheAppAsksAndSaysWhatBuildFourDid() async throws {
    let phone = try await ChatAnswerPhone.arrived(tellsReasons: nil)
    let asked = phone.studio.requests.map {
      DeviceGateRequest.requests(
        session: "supa-1", listsCommands: $0.listsCommands, listsChanges: $0.listsChanges,
        tellsReasons: $0.tellsReasons
      ).command
    }
    #expect(asked == [BuildFour.asks])
    let list = try DeviceClaudeRequestsWire.list(Data(BuildFour.permission.utf8))
    await phone.list(list.requests, waiting: list.waiting)
    #expect(phone.card == nil)
    #expect(phone.answers.waiting(in: phone.tab) == ClaudeWaiting(kind: .permission, words: "approve Write a.txt"))
    #expect(phone.answers.waiting(in: phone.tab)?.reason == nil)
  }

  @Test func buildFourWouldReadPastAReasonItIsNeverSent() throws {
    let line = try DeviceClaudeRequestsWire.line(
      ClaudeRequestList(waiting: ClaudeWaiting(kind: .permission, words: "approve Write a.txt", reason: .changeTooLong))
    )
    let read = try JSONDecoder().decode(BuildFour.List.self, from: line).waiting
    #expect(read == BuildFour.Waiting(kind: .permission, words: "approve Write a.txt"))
  }

  @Test func withThePublishedKageTheAppAsksForQuestionsAlone() async throws {
    let phone = try await ChatAnswerPhone.arrived(listsCommands: nil, listsChanges: nil, tellsReasons: nil)
    #expect(phone.studio.requests.map { [$0.listsCommands, $0.listsChanges] } == [[false, false]])
    await phone.list(try DeviceClaudeRequestsWire.list(Data(BuildThree.question.utf8)).requests)
    await phone.settle()
    await phone.pick("Red")
    await phone.tapSend()
    #expect(phone.sent.map(\.choices) == [[ClaudeChoice(labels: ["Red"])]])
  }

  @Test func theAppStillWritesADecisionAsTheKageThatKnowsOnlyCommandsReadsIt() throws {
    let answer = ClaudeRequestAnswer(request: Self.request, tap: Self.tap, decision: .deny(words: "Use make instead."))
    let written = try JSONSerialization.jsonObject(with: DeviceClaudeRequestsWire.line(answer)) as? NSDictionary
    let recorded = try JSONSerialization.jsonObject(with: Data(CommandsApp.deny.utf8)) as? NSDictionary
    #expect(written == recorded && written != nil)
  }

  @Test func noEarlierAppCanReadAListThatHoldsAChange() throws {
    let line = try DeviceClaudeRequestsWire.line(ClaudeRequestList(requests: [ChangeSamples.request(1)]))
    #expect(throws: DecodingError.self) { try BuildThree.list(line) }
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(CommandsApp.List.self, from: line) }
    let command = try DeviceClaudeRequestsWire.line(ClaudeRequestList(requests: [AllowSamples.request(1)]))
    #expect(try JSONDecoder().decode(CommandsApp.List.self, from: command).requests.count == 1)
  }

  @Test func theAppThatKnowsOnlyCommandsCannotReadTheReplyForADroppedAllowance() throws {
    let reply = { (reply: ClaudeAnswerReply) in
      try JSONDecoder().decode(CommandsApp.Reply.self, from: AnswerSamples.reply(reply).output).reply
    }
    #expect(try reply(.sent) == .sent && reply(.refused) == .refused)
    #expect(throws: DecodingError.self) { try reply(.changed) }
  }

  @Test(
    .timeLimit(.minutes(2)),
    arguments: [[], ["commands"], ["commands", "changes"], ["commands", "changes", "reasons"]])
  func theLiveConnectionAsksOnlyForWhatItIsTold(_ words: [String]) async throws {
    let session = try await LiveSession(writing: [])
    defer { session.removeTab() }
    let phone = try await PairedPhone.paired()
    let link = try await MacLink.open(phone.mac.endpoint, key: phone.keys.view.signingKey)
    let told = ["commands", "changes", "reasons"].map(words.contains)
    var lists = link.requests(session.name, told[0], told[1], told[2], false, false).makeAsyncIterator()
    #expect(try await lists.next() == ClaudeRequestList())
    let asked = try AskedOfKage().requests.filter {
      $0["query"] as? String == "claude-requests"
        && ($0["surfaceID"] as? String)?.uppercased() == session.name.dropFirst("supa-".count).uppercased()
    }
    #expect(!asked.isEmpty)
    let isAsTold = asked.allSatisfy { query in
      ["commands", "changes", "reasons"].map { query[$0] as? String == "1" } == told
    }
    #expect(isAsTold, "\(asked)")
    await link.close()
    try await session.end()
  }
}
