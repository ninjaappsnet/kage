import Foundation
import OSLog
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatAllowTests {
  private typealias Samples = AllowSamples

  private static let settling = ChatAnswerPresenter.settling

  @Test
  func theAppAsksForCommandsOnlyWhereTheMacSaysItKnowsTheWord() async throws {
    for (says, asks) in [(true, true), (nil, false), (false, false)] as [(Bool?, Bool)] {
      let phone = try await ChatAnswerPhone.arrived(listsCommands: says)
      #expect(phone.studio.requests.map(\.listsCommands) == [asks], "\(String(describing: says))")
    }
  }

  @Test
  func theCardIsTheCommandKagesHookWasHanded() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let request = Samples.request(1, Samples.whole)
    await phone.list([request])
    #expect(phone.card?.request == request)
    #expect(phone.card?.isLive == true && phone.card?.isSettled == false && phone.card?.isButtonSettled == false)
    #expect(phone.phone.problems.isEmpty, "\(phone.phone.problems)")
  }

  @Test
  func allowOnceGoesOutForExactlyThisRequestOnce() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let request = Samples.request(1)
    await phone.list([request])
    await phone.settleWhole()
    await phone.tapAllow()
    await phone.send(.allowTapped)
    await phone.send(.denyTapped)
    #expect(phone.sent.map(\.request) == [request.id] && phone.decisions == [.allow])
    #expect(phone.says == .sending)
    await phone.reply(.sent)
    await phone.settleWhole()
    await phone.send(.allowTapped)
    #expect(phone.says == .sent && phone.sent.count == 1)
  }

  @Test
  func allowOnceNeedsTheCardAndItselfInSightForTheSettlingTime() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.long)])
    await phone.show()
    await phone.phone.waitForConnections(.seconds(5))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "it was allowed before its last line was in sight")
    await phone.showButton()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "a finger on its way allowed it")
    await phone.hideButton()
    await phone.phone.waitForConnections(.seconds(2))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "it was allowed while its button was out of sight")
    await phone.showButton()
    await phone.phone.waitForConnections(Self.settling)
    await phone.hide()
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "it was allowed under something")
    await phone.show()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "it was allowed before the card settled again")
    await phone.phone.waitForConnections(.milliseconds(1))
    await phone.tapAllow()
    #expect(phone.decisions == [.allow])
  }

  @Test
  func aButtonThatIsGoneIsNotHeardOnceAnotherOneIsShown() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1)])
    await phone.settleWhole()
    await phone.showButton(by: ChatAnswerPhone.laterView)
    #expect(phone.card?.isButtonSettled == false, "a new button took a tap at once")
    await phone.hideButton()
    await phone.phone.waitForConnections(Self.settling)
    #expect(phone.card?.isButtonSettled == true, "the word of the button that is gone keeps the new one from settling")
    await phone.hideButton(by: ChatAnswerPhone.laterView)
    #expect(phone.card?.isButtonSettled == false)
  }

  @Test
  func dontAllowNeedsOnlyTheCardAndNeverAllows() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1, Samples.long)])
    await phone.tapDeny()
    #expect(phone.sent.isEmpty, "the card took a tap before it settled")
    await phone.settle()
    await phone.tapDeny()
    #expect(phone.decisions == [.deny()])
    await phone.reply(.sent)
    #expect(phone.says == .sent)
  }

  @Test
  func theWordsGoOnlyWithDontAllowAndKeepAllowOnceOff() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1), Samples.request(2)])
    await phone.settleWhole()
    await phone.send(.refusalWordsChanged("Use make instead."))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "the command was allowed while words against it stood in the field")
    await phone.send(.refusalWordsChanged("a\u{1B}[2J"))
    await phone.tapDeny()
    #expect(phone.sent.isEmpty, "words Kage refuses went out")
    await phone.send(.refusalWordsChanged("Use make instead."))
    await phone.tapDeny()
    #expect(phone.decisions == [.deny(words: "Use make instead.")])
    await phone.reply(.sent)
    await phone.list([Samples.request(2)])
    await phone.send(.putAwayTapped)
    #expect(phone.card?.refusalWords == "", "the next card holds the words for the one before")
    await phone.settleWhole()
    await phone.send(.refusalWordsChanged(" \n "))
    await phone.tapAllow()
    #expect(phone.decisions.last == .allow, "spaces count as words")
  }

  @Test(arguments: [AllowSamples.request(1), ChangeSamples.request(1)])
  func allowOnceSettlesAnewWhenTheWordsForARefusalAreCleared(_ request: ClaudeRequest) async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([request])
    await phone.settleWhole()
    await phone.send(.refusalWordsChanged("x"))
    await phone.phone.waitForConnections(.seconds(5))
    await phone.send(.refusalWordsChanged(" "))
    await phone.tapAllow()
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "a finger on its way allowed it when the words were cleared")
    await phone.phone.waitForConnections(.milliseconds(1))
    await phone.tapAllow()
    #expect(phone.decisions == [.allow])
  }

  @Test(arguments: [AllowSamples.request(1), ChangeSamples.request(1)])
  func onlyTheStepFromWordsToNoneMakesAllowOnceWait(_ request: ClaudeRequest) async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([request])
    await phone.settleWhole()
    await phone.send(.refusalWordsChanged(" "))
    #expect(phone.card.map { phone.answers.mayDecide(.allow, on: $0) } == true, "spaces made it wait")
    await phone.send(.refusalWordsChanged("x"))
    await phone.send(.refusalWordsChanged(""))
    #expect(phone.card.map { phone.answers.mayDecide(.deny(), on: $0) } == true, "Don't Allow waits too")
    await phone.hideButton()
    await phone.send(.refusalWordsChanged("x"))
    await phone.send(.refusalWordsChanged(""))
    await phone.phone.waitForConnections(.seconds(5))
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "clearing the words settled a button that is out of sight")
  }

  @Test
  func spacesAloneAreNoWordsForARefusal() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1)])
    await phone.settle()
    await phone.send(.refusalWordsChanged("  "))
    await phone.tapDeny()
    #expect(phone.decisions == [.deny()])
  }

  @Test
  func aCommandTakesNoAnswerOfAQuestionAndAQuestionNoDecision() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1), AnswerSamples.request(2, AnswerSamples.colour)])
    await phone.settleWhole()
    await phone.tapSend()
    await phone.pick("Red")
    #expect(phone.sent.isEmpty, "a command was answered like a question")
    await phone.list([AnswerSamples.request(2, AnswerSamples.colour)])
    await phone.send(.putAwayTapped)
    await phone.settleWhole()
    await phone.pick("Red")
    await phone.tapAllow()
    await phone.tapDeny()
    #expect(phone.sent.isEmpty, "a question was decided like a command")
    await phone.tapSend()
    #expect(phone.sent.map(\.choices) == [[ClaudeChoice(labels: ["Red"])]])
  }

  @Test
  func aCommandThatClosedIsNeverAllowedAndTheNextOneSettlesAnew() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let (first, second) = (Samples.request(1), Samples.request(2, Samples.whole))
    await phone.list([first])
    await phone.settleWhole()
    await phone.list([second])
    #expect(phone.card?.request == first && phone.card?.isLive == false)
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "a closed card allowed something")
    await phone.send(.putAwayTapped)
    #expect(phone.card?.request == second && phone.card?.isButtonSettled == false && phone.card?.isSettled == false)
    await phone.tapAllow()
    #expect(phone.sent.isEmpty, "the next command was allowed before it settled")
    await phone.settleWhole()
    await phone.tapAllow()
    #expect(phone.sent.map(\.request) == [second.id])
  }

  @Test
  func theTapWaitsForTypingAndStaysWithItsOwnCommand() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let (first, second) = (Samples.request(1), Samples.request(2, Samples.whole))
    await phone.phone.type(.lockTapped)
    await phone.list([first])
    await phone.settleWhole()
    await phone.send(.allowTapped)
    #expect(phone.sent.isEmpty, "an allowance went out while typing was locked")
    #expect(phone.phone.biometrics.isAsking)
    await phone.list([second])
    await phone.phone.after { phone.phone.biometrics.succeed() }
    await phone.chat.acceptTyping()
    #expect(phone.sent.map(\.request) == [first.id])
  }

  @Test
  func buttonsThatComeBackAfterAReplySettleAnew() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1)])
    await phone.settleWhole()
    await phone.tapDeny()
    await phone.reply(.closed)
    #expect(phone.says == .notSent(ChatAnswerWords.closed))
    await phone.tapAllow()
    #expect(phone.sent.count == 1, "a finger on its way to Don't Allow allowed the command")
    await phone.phone.waitForConnections(.milliseconds(699))
    await phone.tapAllow()
    #expect(phone.sent.count == 1)
    await phone.phone.waitForConnections(.milliseconds(1))
    await phone.tapAllow()
    #expect(phone.decisions == [.deny(), .allow])
  }

  @Test(arguments: [ClaudeDecision.allow, .deny(words: "Use make instead.")])
  func whenNobodyKnowsOnlyTheSameDecisionGoesAgain(_ decision: ClaudeDecision) async throws {
    let phone = try await ChatAnswerPhone.arrived()
    await phone.list([Samples.request(1)])
    await phone.settleWhole()
    if case .deny(let words?) = decision { await phone.send(.refusalWordsChanged(words)) }
    await (decision == .allow ? phone.tapAllow() : phone.tapDeny())
    await phone.answer(.failure(KageSSHError.closed))
    #expect(phone.says == .unknown)
    let tap = try #require(phone.answers.taps.first?.id)
    await phone.send(.sendAgainTapped(tap))
    #expect(phone.sent.count == 1, "it went again before the card settled anew")
    await phone.settleWhole()
    await phone.send(.refusalWordsChanged("Something else"))
    await phone.send(.allowTapped)
    await phone.send(.denyTapped)
    #expect(phone.sent.count == 1, "another decision went out while the first may count")
    await phone.send(.sendAgainTapped(tap))
    await phone.chat.acceptTyping()
    #expect(phone.sent.count == 2 && phone.sent[1] == phone.sent[0] && phone.decisions == [decision, decision])
  }

  @Test
  func aCardBuiltAgainForAnUnknownDecisionShowsItsWords() async throws {
    let phone = try await ChatAnswerPhone.arrived()
    let request = Samples.request(1)
    await phone.list([request])
    await phone.settle()
    await phone.send(.refusalWordsChanged("Use make instead."))
    await phone.tapDeny()
    await phone.answer(.failure(KageSSHError.closed))
    await phone.phone.send(.projects(.macs(.element(id: phone.tab.mac, action: .faceChosen(.terminal)))))
    await phone.phone.send(.projects(.macs(.element(id: phone.tab.mac, action: .faceChosen(.chat)))))
    await phone.list([request])
    #expect(phone.card?.refusalWords == "Use make instead.")
    #expect(phone.answers.mayChoose == false)
  }

  @Test(.timeLimit(.minutes(1)))
  func aCommandLeavesNoTraceInTheApp() async throws {
    let word = "kagecommand\(UUID().uuidString.prefix(8))"
    let words = "kagewords\(UUID().uuidString.prefix(8))"
    let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
    let planted = home.appending(path: "tmp/planted-\(UUID().uuidString)")
    try Data("x \(word)planted y".utf8).write(to: planted)
    defer { try? FileManager.default.removeItem(at: planted) }
    let start = Date()
    Logger(subsystem: "net.ninjaapps.kage.tests", category: "NoTrace").notice("planted-in-the-log")
    let written = try await StandardOutput.written {
      SupaLogger("NoTrace").info("planted-in-the-output")
      let phone = try await ChatAnswerPhone.arrived()
      let command = ClaudeCommand(text: "echo \(word)", folder: "/tmp/\(word)", description: word)
      await phone.list([Samples.request(1, command)])
      await phone.settleWhole()
      await phone.send(.refusalWordsChanged(words))
      await phone.tapDeny()
      #expect(phone.decisions == [.deny(words: words)])
      await phone.reply(.sent)
      let card = try await ShownCard()
      try await card.list([Samples.request(1, command)])
      #expect(await card.shows(word))
    }
    #expect(NoTrace.files(below: home, holding: word + "planted") == [planted.lastPathComponent])
    try FileManager.default.removeItem(at: planted)
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let logged = try store.getEntries(at: store.position(date: start)).map(\.composedMessage)
    #expect(logged.contains { $0.contains("planted-in-the-log") })
    #expect(written.contains("planted-in-the-output"))
    for secret in [word, words] {
      #expect(NoTrace.files(below: home, holding: secret).isEmpty)
      #expect(logged.allSatisfy { !$0.contains(secret) })
      #expect(!written.contains(secret))
    }
  }
}

enum NoTrace {
  static func files(below folder: URL, holding text: String) -> [String] {
    let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
    return files.filter { url in
      url.path.contains(text) || (try? Data(contentsOf: url))?.range(of: Data(text.utf8)) != nil
    }
    .map(\.lastPathComponent)
  }
}

/// What the app writes to its standard output meanwhile. It is passed on afterwards.
@MainActor
enum StandardOutput {
  static func written(during work: () async throws -> Void) async throws -> String {
    let file = URL(filePath: "/tmp/ko-\(UUID().uuidString.prefix(8))")
    try Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let end = open(file.path, O_WRONLY | O_APPEND)
    fflush(nil)
    let own = dup(STDOUT_FILENO)
    dup2(end, STDOUT_FILENO)
    close(end)
    let result: Result<Void, any Error>
    do { result = .success(try await work()) } catch { result = .failure(error) }
    fflush(nil)
    dup2(own, STDOUT_FILENO)
    close(own)
    let written = try Data(contentsOf: file)
    try FileHandle.standardOutput.write(contentsOf: written)
    try result.get()
    return String(bytes: written, encoding: .utf8) ?? ""
  }
}
