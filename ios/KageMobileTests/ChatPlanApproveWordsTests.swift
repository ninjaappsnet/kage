import Foundation
import Testing

@testable import KageMobileKit

/// What the card says of an approval, written out: never more than is known.
@MainActor
struct ChatPlanApproveWordsTests {
  private typealias Says = ChatAnswerState.Says

  private nonisolated static let sent: [ClaudeModeAfterPlan: String] = [
    .alwaysAsks: "Sent to Claude. Kage asked it to always ask.",
    .changesFiles: "Sent to Claude. Kage asked it to change files without asking.",
    .auto: "Sent to Claude. Kage asked it to go on in auto mode.",
  ]
  private static let open: [(Says, String)] = [
    (.sending, "Sending…"), (.other, "Another answer was sent first"),
    (.changed, "Nothing was approved: the plan changed. Answer in the terminal."),
    (.otherMode, "Nothing was approved: the mode was changed on the Mac."),
    (.notSent("This answer doesn't fit the question. Nothing was sent."), "Nothing was approved."),
    (.notSent("No longer open. Nothing was sent."), "No longer open. Nothing was sent."),
    (.notSent("Kage isn't running."), "Kage isn't running."),
    (
      .unknown,
      "It isn't known whether the approval arrived. Check the terminal, or send it again below the plan's last line."
    ),
  ]
  private static let closed: [(Says, String)] = [
    (.sending, "Sending…"), (.other, "Another answer was sent first. Claude no longer asks this."),
    (.changed, "Nothing was approved: the plan changed. Answer in the terminal."),
    (.otherMode, "Nothing was approved: the mode was changed on the Mac."),
    (
      .notSent("This answer doesn't fit the question. Nothing was sent."),
      "Nothing was approved. Claude no longer asks this."
    ),
    (.notSent("No longer open. Nothing was sent."), "Nothing was approved. Claude no longer asks this."),
    (.notSent("Kage isn't running."), "Nothing was approved. Claude no longer asks this."),
    (.unknown, "It isn't known whether the approval arrived. Check the terminal."),
  ]

  private static func card(_ request: ClaudeRequest, words: String = "") -> ChatAnswerState.Card {
    let tab = ProjectsFeature.OpenTab(mac: UUID(), tab: MacSnapshot.firstTab)
    var card = ChatAnswerState.Card(tab: tab, session: "supa-1", request: request)
    card.refusalWords = words
    return card
  }

  private static func tap(_ answer: ClaudeRequestAnswer, _ says: Says) -> ChatAnswerState.Tap {
    ChatAnswerState.Tap(answer: answer, mac: UUID(), session: "supa-1", says: says)
  }

  private static func approval(_ mode: ClaudeModeAfterPlan, _ says: Says) -> ChatAnswerState.Tap {
    tap(ClaudeRequestAnswer(request: PlanSamples.request(1).id, tap: UUID(), approvingWith: mode), says)
  }

  @Test(arguments: ClaudeModeAfterPlan.allCases)
  func everyReplyToAnApprovalIsSaidInItsWords(_ mode: ClaudeModeAfterPlan) throws {
    let card = Self.card(PlanSamples.approvable(mode))
    let sent = try #require(Self.sent[mode])
    for (says, words) in Self.open + [(.sent, sent)] {
      #expect(PlanCardWords.status(Self.approval(mode, says)) == words, "\(says)")
    }
    for (says, words) in Self.closed + [(.sent, sent)] {
      #expect(PlanCardWords.ending(after: Self.approval(mode, says), on: card) == words, "\(says) on a closed card")
    }
  }

  /// The mode in Kage's request is all that is known of the mode Claude is in.
  @Test(arguments: ClaudeModeAfterPlan.allCases)
  func onlyTheRowOfAlwaysAsksSaysThatClaudeAsks(_ mode: ClaudeModeAfterPlan) {
    let card = Self.card(PlanSamples.approvable(mode))
    for (says, _) in Self.open + [(.sent, "")] {
      let tap = Self.approval(mode, says)
      for words in [PlanCardWords.status(tap), PlanCardWords.ending(after: tap, on: card)] {
        #expect(!words.contains("asks first") && !words.contains("Claude is in"), "\(words)")
        #expect(!words.contains("file") || mode == .changesFiles, "\(words)")
      }
    }
  }

  @Test
  func aPlanSentBackIsSaidAsBefore() {
    let words = "Leave the second step out."
    let card = Self.card(PlanSamples.approvable(), words: words)
    let answer = ClaudeRequestAnswer(request: card.request.id, tap: UUID(), decision: .deny(words: words))
    let gone = " Claude no longer asks this."
    for (says, words) in [
      (.sent, ["Sent to Claude. It goes on with your words.", "Sent to Claude. It goes on with your words."]),
      (
        .unknown,
        ["It isn't known whether the answer arrived.", "It isn't known whether the answer arrived." + gone]
      ),
      (
        .notSent("No longer open. Nothing was sent."),
        [
          "No longer open. Nothing was sent.",
          "No longer open. Nothing was sent. Your words are still here to copy.",
        ]
      ),
    ] as [(Says, [String])] {
      let tap = Self.tap(answer, says)
      #expect([PlanCardWords.status(tap), PlanCardWords.ending(after: tap, on: card)] == words)
    }
  }

  @Test
  func wordsWrittenAfterARefusedApprovalAreStillThereToCopy() {
    let card = Self.card(PlanSamples.approvable(), words: "Leave the second step out.")
    for says in [Says.otherMode, .notSent(ChatAnswerWords.refused)] {
      #expect(
        PlanCardWords.ending(after: Self.approval(.auto, says), on: card)
          == "No longer open. Nothing was sent. Your words are still here to copy.")
    }
  }

  @Test
  func aChangedFileKeepsItsOwnWords() {
    #expect(
      ChatAnswerWords.status(.changed, on: ChangeSamples.request(1))
        == "Allow Once wasn't passed on: the file changed. Answer in the terminal.")
  }
}
