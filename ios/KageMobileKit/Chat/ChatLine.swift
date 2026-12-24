import Foundation

/// One line of the chat. A step of Claude's and its result are one line, whichever page each came with.
struct ChatLine: Equatable, Identifiable, Sendable {
  enum Kind: Equatable, Sendable {
    case message(String, images: Int)
    case reply(String)
    case step(ChatStep)
    case compacted
    case problem(String)
    case notShown
    /// Written here and not in the conversation yet.
    case sent(SentMessage, mayGoAgain: Bool)
  }

  var id: DeviceChatEntry.ID
  var kind: Kind
  var isCut = false
  /// What it names and the Mac lets the device open.
  var files: [ChatFile] = []
  /// It is the step of a plan that waits, and says under itself where the plan is answered.
  var saysPlanAnswer = false
  /// False on a message written here while a plan waits: the chat offers the terminal once, with the plan.
  var offersTerminal = true
}

struct ChatStep: Equatable, Sendable {
  enum Outcome: Equatable, Sendable {
    case none
    case waiting
    case done
    case failed
  }

  var toolUseID: String
  var name: String
  var summary: String
  var outcome: Outcome
  var stepAt: DeviceChatEntry.ID
  var resultAt: DeviceChatEntry.ID?
}

extension ChatLine {
  private struct Result {
    var id: DeviceChatEntry.ID
    var isError: Bool
    var isHidden: Bool
  }

  static func lines(_ entries: [DeviceChatEntry]) -> [ChatLine] {
    var results: [String: Result] = [:]
    var lastMessage = entries.startIndex
    for (index, entry) in entries.enumerated() {
      switch entry.kind {
      case .result(let step, let isError, let isHidden):
        results[step] = Result(id: entry.id, isError: isError, isHidden: isHidden)
      case .user: lastMessage = index
      default: break
      }
    }
    return entries.enumerated().compactMap { index, entry in
      kind(entry, results, isAnswered: index < lastMessage).map {
        ChatLine(id: entry.id, kind: $0, isCut: entry.isCut, files: ChatFile.named(by: entry))
      }
    }
  }

  private static func kind(_ entry: DeviceChatEntry, _ results: [String: Result], isAnswered: Bool) -> Kind? {
    switch entry.kind {
    case .user(let text, let images): .message(text.trimmingCharacters(in: .whitespacesAndNewlines), images: images)
    case .assistant(let text): text.allSatisfy(\.isWhitespace) ? nil : .reply(text)
    case .step(let id, let name, let summary):
      switch results[id] {
      case .some(let result) where result.isHidden: nil
      case .some(let result):
        .step(
          ChatStep(
            toolUseID: id, name: name, summary: summary, outcome: result.isError ? .failed : .done, stepAt: entry.id,
            resultAt: result.id))
      case nil:
        .step(
          ChatStep(
            toolUseID: id, name: name, summary: summary, outcome: isAnswered ? .none : .waiting, stepAt: entry.id))
      }
    case .result: nil
    case .compacted: .compacted
    case .problem(let text): .problem(text)
    case .notShown: .notShown
    }
  }
}
