import Foundation
import NIOCore
import Testing

@testable import KageMobileKit

extension ChatFeatureTests {
  private static let steps = ChatPages(rows: [
    .user(text: "Run the tests", images: 0), .step(toolUseID: "t1", name: "Bash", summary: "Run the tests"),
    .result(toolUseID: "t1", isError: true, isHidden: false), .assistant(text: "One failed."),
  ])

  private func steps(_ entries: [DeviceChatEntry.Kind]) -> [ChatStep] {
    ChatRows(ChatPages(rows: entries).page(from: 0, upTo: entries.count)).lines.compactMap {
      if case .step(let step) = $0.kind { step } else { nil }
    }
  }

  @Test
  func aStepAndItsResultAreOneLineWhicheverPageEachCameWith() async {
    let failed = ChatLine(
      id: "10.0",
      kind: .step(
        ChatStep(
          toolUseID: "t1", name: "Bash", summary: "Run the tests", outcome: .failed, stepAt: "10.0", resultAt: "20.0")))
    let newer = PhoneWithMac()
    await newer.openChat(showing: Self.steps.page(1...2))
    #expect(newer.chat.lines.count == 2)
    await newer.theMac { $0.sendChat(.added(Self.steps.page(3...4))) }
    #expect(newer.chat.lines.map(\.text) == ["> Run the tests", "[Bash] Run the tests", "One failed."])
    #expect(newer.chat.lines.dropFirst().first == failed)

    let older = PhoneWithMac()
    await older.openChat(showing: Self.steps.page(3...4))
    #expect(older.chat.lines.map(\.text) == ["One failed."], "a result shows without its step")
    await older.send(.chat(.olderWanted))
    await older.theMac { $0.sendChat(.older(Self.steps.page(1...2))) }
    #expect(older.chat.lines == newer.chat.lines)
  }

  @Test
  func aHiddenStepIsNoLine() {
    let lines = ChatRows(
      ChatPages(rows: [
        .step(toolUseID: "t1", name: "Read", summary: "a"), .step(toolUseID: "t2", name: "Read", summary: "b"),
        .result(toolUseID: "t1", isError: false, isHidden: true),
        .result(toolUseID: "t2", isError: false, isHidden: false),
      ]).page(1...4)
    ).lines
    #expect(lines.map(\.text) == ["[Read] b"])
  }

  @Test
  func aStepWithoutAResultWaitsForItOnlyUntilTheNextMessageOfTheUser() {
    let step = DeviceChatEntry.Kind.step(toolUseID: "t1", name: "Bash", summary: "Build")
    #expect(steps([step]).map(\.outcome) == [.waiting])
    #expect(steps([step, .assistant(text: "Meanwhile")]).map(\.outcome) == [.waiting])
    #expect(steps([step, .user(text: "Stop", images: 0)]).map(\.outcome) == [.none])
    #expect(steps([step, .result(toolUseID: "t1", isError: false, isHidden: false)]).map(\.outcome) == [.done])
  }

  @Test
  func everyOtherEntryIsALineAndTextWithoutAWordIsNone() {
    let page = DeviceChatPage(
      conversation: "first", from: 0, upTo: 60,
      entries: [
        .init(id: "0.0", kind: .user(text: "Look at these", images: 2), isCut: false),
        .init(id: "10.0", kind: .assistant(text: " \n"), isCut: false),
        .init(id: "20.0", kind: .assistant(text: "A long answer"), isCut: true),
        .init(id: "30.0", kind: .compacted, isCut: false),
        .init(id: "40.0", kind: .problem(text: "Overloaded"), isCut: false),
        .init(id: "50.0", kind: .notShown, isCut: false),
      ])
    #expect(
      ChatRows(page).lines == [
        ChatLine(id: "0.0", kind: .message("Look at these", images: 2)),
        ChatLine(id: "20.0", kind: .reply("A long answer"), isCut: true), ChatLine(id: "30.0", kind: .compacted),
        ChatLine(id: "40.0", kind: .problem("Overloaded")), ChatLine(id: "50.0", kind: .notShown),
      ])
  }

  private static func ask(_ resultAt: DeviceChatEntry.ID?) -> DeviceChatAsk {
    .details(conversation: "first", toolUseID: "t1", stepAt: "10.0", resultAt: resultAt)
  }

  private static func details(output: String?, conversation: String = "first") -> DeviceChatDetails {
    DeviceChatDetails(
      conversation: conversation, toolUseID: "t1", path: nil, input: "make test", diff: nil, output: output,
      isCut: false)
  }

  @Test
  func aStepOpensToItsDetailsWhichAreAskedForOnce() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: Self.steps.page(1...4))
    #expect(phone.chatAsks.isEmpty, "details are loaded before a step is opened")
    await phone.send(.chat(.stepTapped("t1")))
    #expect(phone.state.chat.openSteps == ["t1"])
    #expect(phone.chatAsks == [Self.ask("20.0")])
    #expect(phone.state.chat.details["t1"]?.shown == nil)
    await phone.theMac { $0.sendChat(.details(Self.details(output: "1 failed"))) }
    #expect(phone.state.chat.details["t1"]?.shown?.output == "1 failed")
    await phone.send(.chat(.stepTapped("t1")))
    #expect(phone.state.chat.openSteps.isEmpty)
    await phone.send(.chat(.stepTapped("t1")))
    #expect(phone.chatAsks.count == 1)
  }

  @Test
  func anOpenStepGetsItsOutputOnceItsResultComes() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: Self.steps.page(1...2))
    await phone.send(.chat(.stepTapped("t1")))
    await phone.theMac { $0.sendChat(.details(Self.details(output: nil))) }
    await phone.theMac { $0.sendChat(.added(Self.steps.page(3...4))) }
    #expect(phone.chatAsks == [Self.ask(nil), Self.ask("20.0")])
    #expect(phone.state.chat.details["t1"]?.shown?.input == "make test", "the command went away meanwhile")
    await phone.theMac { $0.sendChat(.details(Self.details(output: "1 failed"))) }
    #expect(phone.state.chat.details["t1"]?.shown?.output == "1 failed")
  }

  @Test
  func detailsThatWereOnTheirWayWhenTheConnectionDroppedAreAskedForAgain() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: Self.steps.page(1...4))
    await phone.send(.chat(.stepTapped("t1")))
    await phone.dropAndClose()
    await phone.reconnect()
    #expect(phone.chatAsks.isEmpty)
    await phone.theMac { $0.sendChat(.opened(Self.steps.page(1...4))) }
    #expect(phone.chatAsks == [Self.ask("20.0")], "the open step waits forever")
  }

  @Test
  func detailsOfAnotherConversationAreNotShownAndItsStepsStartClosed() async {
    let phone = PhoneWithMac()
    await phone.openChat(showing: Self.steps.page(1...4))
    await phone.send(.chat(.stepTapped("t1")))
    var next = Self.steps
    next.conversation = "second"
    await phone.theMac { $0.sendChat(.opened(next.page(1...4))) }
    #expect(phone.state.chat.rows?.conversation == "second")
    #expect(phone.state.chat.openSteps.isEmpty)
    await phone.theMac { $0.sendChat(.details(Self.details(output: "old"))) }
    #expect(phone.state.chat.details.isEmpty)
  }

  @Test
  func aFrameIsReadOnlyOnceAllOfItHasCome() throws {
    let frames: [DeviceChatFrame] = [
      .opened(Self.steps.page(1...4)), .added(ChatPages.empty("é 👋")), .unreadable,
    ]
    let bytes = try frames.reduce(Data()) { try $0 + DeviceChatWire.line($1) }
    for length in [1, 7, 64, bytes.count] {
      var reader = ChatFrameReader()
      var read: [DeviceChatFrame] = []
      var sent = 0
      while sent < bytes.count {
        let piece = bytes.dropFirst(sent).prefix(length)
        var buffer = ByteBuffer(bytes: piece)
        reader.append(&buffer)
        sent += piece.count
        while let frame = try reader.next() { read.append(frame) }
      }
      #expect(read == frames, "in pieces of \(length) bytes")
    }
    var reader = ChatFrameReader()
    var half = ByteBuffer(bytes: try DeviceChatWire.line(frames[0]).dropLast())
    reader.append(&half)
    #expect(try reader.next() == nil)
  }

  @Test
  func aLineThatIsNoFrameOrTooLongEndsTheChat() throws {
    var wrong = ChatFrameReader()
    var line = ByteBuffer(string: "{\"another\": 1}\n")
    wrong.append(&line)
    #expect(throws: SessionWatchProblem.unreadable) { try wrong.next() }
    var long = ChatFrameReader()
    var bytes = ByteBuffer(repeating: UInt8(ascii: "a"), count: DeviceChatWire.longestLine + 1)
    long.append(&bytes)
    #expect(throws: SessionWatchProblem.unreadable) { try long.next() }
  }
}
