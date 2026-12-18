/// One line of the chat. A step of Claude's and its result are one line, whichever page each came with.
struct ChatLine: Equatable, Identifiable, Sendable {
  enum Kind: Equatable, Sendable {
    case message(String, images: Int)
    case reply(String)
    case step(ChatStep)
    case compacted
    case problem(String)
    case notShown
  }

  var id: DeviceChatEntry.ID
  var kind: Kind
  var isCut = false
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
  static func lines(_ entries: [DeviceChatEntry]) -> [ChatLine] { [] }
}
