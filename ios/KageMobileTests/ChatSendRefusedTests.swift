import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ChatSendRefusedTests {
  struct Reason: CustomTestStringConvertible {
    var obstacle: DeviceSayObstacle
    var words: String
    var offersTerminal = true

    var testDescription: String { "\(obstacle)" }
  }

  nonisolated static let reasons = [
    Reason(obstacle: .waiting, words: "waiting for an answer"), Reason(obstacle: .notRunning, words: "isn't running"),
    Reason(obstacle: .notReady, words: "isn't ready"),
    Reason(obstacle: .otherConversation, words: "another conversation", offersTerminal: false),
    Reason(obstacle: .toolsKeepComing, words: "one tool after another"),
    Reason(obstacle: .outOfTime, words: "took too long"),
    Reason(obstacle: .anotherMessage, words: "another message", offersTerminal: false),
    Reason(obstacle: .promptUnreadable, words: "can't read Claude's prompt"),
    Reason(obstacle: .twoDrafts, words: "two drafts"),
    Reason(obstacle: .promptDiffers, words: "changed"),
    Reason(obstacle: .markUnknown, words: "can't read or save"),
    Reason(obstacle: .whiteSpace, words: "empty lines or spaces. Clear it there"),
    Reason(obstacle: .command, words: "begin with /"),
    Reason(obstacle: .tooLong, words: "100 lines", offersTerminal: false),
  ]

  @Test(arguments: reasons)
  func aMessageThatWasNotTypedIsBackInTheBoxWithTheReason(_ reason: Reason) async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("Yes, do it")
    await chat.answer(.notTyped(reason.obstacle))
    #expect(chat.box == "Yes, do it" && chat.messages.isEmpty)
    #expect(chat.notice?.text.contains(reason.words) == true, "\(chat.notice?.text ?? "no reason")")
    #expect(chat.notice?.offersTerminal == reason.offersTerminal)
    #expect(chat.notice?.text.contains("draft may be set aside") == false, "nothing was written, so nothing is left")
    await chat.passes(60)
    #expect(chat.said.count == 1, "it went out again without a tap")
    await chat.tapSend()
    #expect(chat.said.count == 2 && chat.notice == nil && chat.phases == [.sending])
  }

  @Test(arguments: [
    DeviceSayObstacle.waiting, .notRunning, .promptUnreadable, .promptDiffers, .twoDrafts, .markUnknown, .whiteSpace,
  ])
  func aMessageOfWhichOnlyTheKeysBeforeItWereTypedIsBackAndSaysWhatTheyMayHaveLeft(
    _ obstacle: DeviceSayObstacle
  ) async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("Yes, do it")
    await chat.answer(.keysOnly(obstacle))
    #expect(chat.box == "Yes, do it" && chat.messages.isEmpty)
    let notice = try #require(chat.notice)
    #expect(notice.text.hasPrefix(obstacle.notice.text) && notice.offersTerminal)
    for mark in [".", ",", ";", ":"] { #expect(notice.text.contains("“\(mark)”"), "\(notice.text)") }
    #expect(notice.text.contains("may stand in the prompt") && notice.text.contains("a draft may be set aside"))
    await chat.passes(60)
    #expect(chat.said.count == 1, "it went out again without a tap")
  }

  @Test
  func whatWasWrittenMeanwhileIsKeptBehindTheTextThatComesBack() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("first")
    await chat.write("second")
    await chat.answer(.notTyped(.waiting))
    #expect(chat.box == "first\nsecond")
  }

  @Test(
    arguments: [
      (DeviceSayObstacle.waiting, "asked something"), (.notRunning, "isn't running"), (.outOfTime, "took too long"),
      (.promptDiffers, "didn't show it alone"), (.promptUnreadable, "couldn't read"),
      (.markUnknown, "couldn't save"),
    ])
  func aTextThatStandsInThePromptSaysSoAndIsNotOfferedAgainByItself(
    _ obstacle: DeviceSayObstacle, _ words: String
  ) async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("Yes, do it")
    await chat.answer(.standsInPrompt(obstacle))
    #expect(chat.phases == [.stands(obstacle)] && chat.box.isEmpty)
    let doubt = try #require(chat.messages.first?.doubt)
    #expect(doubt.hasPrefix("Not sent.") && doubt.contains("or its beginning") && doubt.contains(words), "\(doubt)")
    await chat.passes(60)
    #expect(chat.phases == [.stands(obstacle)] && chat.said.count == 1)
    await chat.chat(.added(ChatPages.talk(2).saying("Yes, do it").page(3...3)))
    #expect(chat.messages.isEmpty, "the person sent it from the terminal and it still says unsent")
  }

  nonisolated static let refusedHere: [(String, String)] = [
    ("/clear", "begin with /"), (" /model opus", "begin with /"), ("/compact\nand more", "begin with /"),
    ("/cl\u{200B}ear", "begin with /"), (String(repeating: "é", count: 7_501), "Too long"),
    ("first" + String(repeating: "\nline", count: 100), "Too long"),
  ]

  @Test(arguments: refusedHere)
  func whatTheMacWouldRefuseIsRefusedHereBeforeAnythingGoesOut(_ text: String, _ words: String) async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.write(text)
    await chat.tapSend()
    #expect(chat.box == text && chat.messages.isEmpty && chat.typing.endpoints.isEmpty)
    #expect(chat.notice?.text.contains(words) == true, "\(chat.notice?.text ?? "no reason")")
    await chat.write(text + " ")
    #expect(chat.notice == nil, "the reason stays after the text was changed")
  }

  @Test
  func nothingButSpacesIsNoMessage() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say(" \n\t")
    #expect(chat.messages.isEmpty && chat.typing.endpoints.isEmpty && chat.notice == nil)
  }

  @Test
  func aDeviceThatMayOnlyWatchIsToldSoAndKeepsTheText() async throws {
    for isNoticedByTheGate in [false, true] {
      let chat = try await ChatSendPhone.arrived()
      await chat.write("hello")
      await chat.tapSend()
      if isNoticedByTheGate {
        await chat.acceptTyping()
        await chat.answer(.success(.refused(.needsTypingKey)))
      } else {
        await chat.phone.after { chat.typing.refuse(KageSSHError.notAccepted) }
      }
      #expect(chat.box == "hello" && chat.messages.isEmpty)
      let reason = try #require(chat.notice?.text)
      #expect(reason.contains("Typing is off for this device on Studio") && reason.contains("Settings"), "\(reason)")
      #expect(chat.phone.problems.isEmpty, "\(chat.phone.problems)")
    }
  }

  @Test
  func anOlderKageOnTheMacIsNamedAsTheReason() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("hello")
    await chat.answer(.success(.refused(.unknownAction)))
    #expect(chat.box == "hello" && chat.messages.isEmpty)
    #expect(chat.notice?.text.contains("Update Kage on Studio") == true, "\(chat.notice?.text ?? "")")
  }

  @Test
  func aMessageThatNeverLeftTheDeviceIsBackInTheBox() async throws {
    let unreachable = try await ChatSendPhone.arrived()
    await unreachable.write("hello")
    await unreachable.tapSend()
    await unreachable.phone.after { unreachable.typing.refuse(KageSSHError.unreachable) }
    #expect(unreachable.box == "hello" && unreachable.messages.isEmpty && unreachable.notice != nil)

    let unopened = try await ChatSendPhone.arrived()
    await unopened.say("hello")
    await unopened.answer(.failure(TypingActionProblem.notReached("The Mac closed the connection.")))
    #expect(unopened.box == "hello" && unopened.messages.isEmpty && unopened.notice != nil)
  }

  @Test
  func withoutFaceIDNothingGoesOutAndTheTextIsBack() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.phone.wait(TypingPhone.fiveMinutes)
    await chat.write("hello")
    await chat.tapSend()
    await chat.phone.after { chat.phone.biometrics.fail() }
    #expect(chat.said.isEmpty && chat.typing.endpoints.isEmpty && chat.box == "hello" && chat.messages.isEmpty)
    #expect(chat.notice?.text.contains("unlocked") == true, "\(chat.notice?.text ?? "")")
  }

  @Test
  func aMessageThatNeverLeftWhileItsChatWasLeftStandsThereAsNotSent() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.write("hello")
    await chat.tapSend()
    let other = ProjectsFeature.OpenTab(mac: chat.tab.mac, tab: MacSnapshot.secondTab)
    await chat.open(other, showing: ChatPages.talk(1, conversation: "second").page(1...1))
    await chat.phone.after { chat.typing.refuse(KageSSHError.unreachable) }
    #expect(chat.state.drafts[other] == nil && chat.state.chatSend.notices[other] == nil)
    await chat.open(chat.tab, showing: ChatPages.talk(1).page(1...1))
    #expect(chat.said.isEmpty && chat.box == "hello" && chat.messages.isEmpty)
    #expect(chat.notice?.text.hasPrefix("Not sent.") == true, "\(chat.notice?.text ?? "")")
  }

  @Test
  func aMessageThatNeverLeftWhenTheAppWasLeftStandsThereAsNotSent() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.write("hello")
    await chat.tapSend()
    await chat.phone.send(.scenePhaseChanged(.background))
    #expect(chat.said.isEmpty && chat.box == "hello" && chat.messages.isEmpty)
    #expect(chat.notice?.text.hasPrefix("Not sent.") == true, "\(chat.notice?.text ?? "")")
  }

  @Test
  func aMessageWhoseOwnChannelEndsMayHaveArrivedAndIsNotOfferedAsUnsent() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("hello")
    await chat.answer(.failure(KageSSHError.closed))
    #expect(chat.typing.connection?.isToldToClose == false, "the typing connection went with it")
    #expect(chat.phases == [.unknown(.cutOff)])
    #expect(chat.messages.first?.doubt?.hasPrefix("May have arrived") == true)
    #expect(chat.box.isEmpty && chat.notice == nil, "the text is offered as unsent though Claude may have it")
    #expect(chat.said == ["hello"])
  }

  @Test
  func anAnswerTheAppCannotReadLeavesTheMessageInDoubt() async throws {
    let chat = try await ChatSendPhone.arrived()
    await chat.say("hello")
    await chat.answer(.success(KageSSHOutput(exitStatus: 0, output: Data("{}".utf8))))
    #expect(chat.phases == [.unknown(.cutOff)] && chat.box.isEmpty)
  }
}
