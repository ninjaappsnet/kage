import Foundation
import OSLog
import Testing

@testable import KageMobileKit

/// Named, so that a failure doesn't print it.
struct LongText: CustomTestStringConvertible {
  var testDescription: String
  var text: String

  init(_ name: String, _ text: String) { (testDescription, self.text) = (name, text) }
}

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct TypingLongPasteTests {
  nonisolated static let words =
    "Too long, so nothing was typed: at most 100,000 characters at once, fewer with accents or emoji."
  nonisolated private static let limit = 100_000
  nonisolated private static let longest = [
    LongText("letters", String(repeating: "a", count: limit)),
    LongText("accents", String(repeating: "\u{E9}", count: limit / 2)),
    LongText("emoji", String(repeating: "\u{1F44D}", count: limit / 4)),
  ]
  nonisolated static let tooLong = String(repeating: "a", count: limit) + "b"

  nonisolated private static func inputs(_ text: String) -> [TypingInput] {
    [.paste(text, pressesReturn: false), .paste(text, pressesReturn: true), .key(TerminalKey(.text(text)))]
  }

  private func ready() async throws -> TypingPhone {
    let phone = try TypingPhone()
    await phone.arriveReady()
    try #require(phone.content == TypingLockFeatureTests.ready)
    return phone
  }

  private func expectOnlyTheWords(_ input: TypingInput, on phone: TypingPhone) async {
    let before = phone.allButTheWords
    #expect(!phone.controls.input(input), "it was handed on")
    await phone.settle()
    #expect(phone.allButTheWords == before, "the refusal did more than say the words")
    #expect(phone.content.inputProblem == Self.words)
  }

  @Test(arguments: longest)
  func aTextOfExactlyTheLimitIsTypedWhole(_ long: LongText) async throws {
    let phone = try await ready()
    let text = long.text
    for input in Self.inputs(text) { #expect(phone.controls.input(input)) }
    let isWhole = phone.typing.texts == [text, text + "\r", text]
    #expect(isWhole)
    #expect(phone.content.inputProblem == nil)
  }

  @Test(arguments: longest)
  func oneByteMoreIsRefusedWholeWhateverWayItCame(_ long: LongText) async throws {
    for input in Self.inputs(long.text + "b") {
      let phone = try await ready()
      await expectOnlyTheWords(input, on: phone)
      #expect(phone.typing.texts.isEmpty, "the attachment got something")
      #expect(phone.problems == [])
    }
  }

  @Test(arguments: [false, true])
  func theTextStaysInTheBoxAndTheWordsGoWithTheNextInputThatIsTyped(pressesReturn: Bool) async throws {
    let phone = try await ready()
    var draft = Self.tooLong
    phone.controls.send(&draft, pressesReturn: pressesReturn)
    #expect(draft == Self.tooLong && phone.content.inputProblem == Self.words)
    await phone.type(.used)
    #expect(phone.content.inputProblem == Self.words)
    draft.removeLast()
    phone.controls.send(&draft, pressesReturn: pressesReturn)
    #expect(draft.isEmpty && phone.typing.texts.map(\.utf8.count) == [Self.limit + (pressesReturn ? 1 : 0)])
    #expect(phone.content.inputProblem == nil)
  }

  @Test
  func whileTypingIsLockedNoFaceIDIsAskedForAndTheWordsOutliveTheUnlocking() async throws {
    let phone = try await ready()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    for input in Self.inputs(Self.tooLong) { await expectOnlyTheWords(input, on: phone) }
    #expect(phone.content.lock == .locked && phone.biometrics.asked == 1)
    await phone.unlock()
    #expect(phone.content.isReady && phone.content.inputProblem == Self.words)
    await phone.press("1")
    #expect(phone.typing.texts == ["1"] && phone.content.inputProblem == nil)
  }

  @Test
  func whileFaceIDIsAskedForThePromptStays() async throws {
    let phone = try await ready()
    await phone.type(.lockTapped)
    await phone.after { phone.typing.end() }
    await phone.type(.typeTapped)
    await expectOnlyTheWords(.paste(Self.tooLong, pressesReturn: true), on: phone)
    #expect(phone.biometrics.isAsking && phone.content.lock == .asking)
  }

  @Test
  func aMacTypingRestsOnIsNotWoken() async throws {
    let phone = try await ready()
    await phone.after { phone.typing.endAttach(.ended) }
    try #require(phone.content.rest == .paused)
    await expectOnlyTheWords(.paste(Self.tooLong, pressesReturn: false), on: phone)
    #expect(phone.content.rest == .paused && phone.typing.attaches == 1)
  }

  @Test
  func beforeTheSessionIsOpenItIsRefusedForItsLengthToo() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    await phone.show(.first)
    await expectOnlyTheWords(.paste(Self.tooLong, pressesReturn: false), on: phone)
    await phone.openTyping()
    #expect(phone.content.isReady && phone.typing.texts == [])
  }

  @Test
  func aRefusedTextIsNoUse() async throws {
    let phone = try await ready()
    await phone.wait(.seconds(299))
    await expectOnlyTheWords(.paste(Self.tooLong, pressesReturn: false), on: phone)
    await phone.wait(.seconds(1))
    #expect(phone.content.lock == .locked, "the refused text counted as a use")
    #expect(phone.content.inputProblem == Self.words)
  }

  @Test(arguments: [false, true])
  func typingThatIsOverdueLocksAndAsksForNothing(isRepeat: Bool) async throws {
    let phone = try await ready()
    phone.suspend(for: TypingPhone.fiveMinutes)
    await phone.type(phone.made(.paste(Self.tooLong, pressesReturn: false), isRepeat: isRepeat))
    #expect(phone.content.lock == .locked && phone.biometrics.asked == 1)
    #expect(phone.content.reason == "The app wasn't used for 5 minutes.")
    #expect(phone.content.inputProblem == Self.words)
    #expect(phone.typing.connection?.isToldToClose == true && phone.typing.texts == [])
  }

  enum Elsewhere: CaseIterable {
    case anotherSession
    case underASheet
    case beforeTypingWasLocked
  }

  @Test(arguments: Elsewhere.allCases)
  func whatWasNotMeantForTheSessionOnScreenSaysNothing(_ elsewhere: Elsewhere) async throws {
    let phone = try await ready()
    let controls = phone.controls
    let press = controls.press()
    switch elsewhere {
    case .anotherSession: await phone.replaceFirstSession()
    case .underASheet: await phone.type(.coverChanged(true))
    case .beforeTypingWasLocked: await phone.type(.lockTapped)
    }
    let before = phone.allButTheWords
    #expect(!press.write(.paste(Self.tooLong, pressesReturn: true), false))
    await phone.settle()
    #expect(phone.content.inputProblem == nil && phone.allButTheWords == before)
  }

  @Test(arguments: [TypingPhone.Shown.second, .mini])
  func theWordsGoWhenAnotherSessionIsShownAndDoNotComeBack(next: TypingPhone.Shown) async throws {
    let phone = try await ready()
    await expectOnlyTheWords(.paste(Self.tooLong, pressesReturn: false), on: phone)
    await phone.show(next)
    #expect(phone.content.inputProblem == nil)
    await phone.show(.first)
    #expect(phone.content.inputProblem == nil)
  }

  @Test
  func theWordsGoAlsoWhenTheOtherSessionIsShownBehindTheAppsLock() async throws {
    let phone = try await ready()
    await expectOnlyTheWords(.paste(Self.tooLong, pressesReturn: false), on: phone)
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.content.inputProblem == Self.words)
    await phone.show(.second, live: false)
    #expect(phone.content.inputProblem == nil)
  }

  @Test
  func aPhotoStillGoesAndLeavesTheWords() async throws {
    let phone = try await ready()
    await expectOnlyTheWords(.paste(Self.tooLong, pressesReturn: false), on: phone)
    await phone.choosePhotos([ChosenImage { Data([0xFF, 0xD8, 0xFF]) }])
    #expect(phone.content.reason == "Sending a photo…" && phone.content.inputProblem == Self.words)
    await phone.after { phone.typing.answerUpload(.success("/tmp/kage/device-1.jpg")) }
    #expect(phone.typing.texts == ["/tmp/kage/device-1.jpg"])
    #expect(phone.content.reason == nil && phone.content.inputProblem == Self.words)
  }

  @Test(.timeLimit(.minutes(1)))
  func nothingOfTheTextIsLogged() async throws {
    let word = "kagepaste\(UUID().uuidString.prefix(8))"
    let start = Date()
    Logger(subsystem: "net.ninjaapps.kage.tests", category: "NoTrace").notice("planted-in-the-log")
    let written = try await StandardOutput.written {
      SupaLogger("NoTrace").info("planted-in-the-output")
      let phone = try await ready()
      for input in Self.inputs(word + Self.tooLong) { await expectOnlyTheWords(input, on: phone) }
    }
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let logged = try store.getEntries(at: store.position(date: start)).map(\.composedMessage)
    #expect(logged.contains { $0.contains("planted-in-the-log") } && written.contains("planted-in-the-output"))
    #expect(!written.contains(word) && logged.allSatisfy { !$0.contains(word) })
    let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)
    #expect(NoTrace.files(below: home, holding: word).isEmpty)
  }
}
