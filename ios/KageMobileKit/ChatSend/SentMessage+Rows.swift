import Foundation

/// Which rows of a conversation are the messages sent from here.
extension ChatSendState {
  func message(_ id: SentMessage.ID) -> SentMessage? { messages.first { $0.id == id } }

  mutating func change(_ id: SentMessage.ID, to phase: SentMessage.Phase) {
    guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
    messages[index].phase = phase
  }

  /// Takes the messages off the list that the conversation shows now, and returns them. Every row is one message, the
  /// oldest with its words, or several that Claude read together.
  mutating func follow(_ rows: ChatRows, in tab: ProjectsFeature.OpenTab) -> [SentMessage.ID] {
    if taken[tab]?.conversation != rows.conversation { taken[tab] = nil }
    var shown: [SentMessage.ID] = []
    for entry in rows.entries {
      guard case .user(let text, _) = entry.kind, taken[tab]?.rows.contains(entry.row) != true else { continue }
      let fitting = messages.filter { $0.tab == tab && $0.canBe(entry.row, in: rows.conversation) }
      let found = Self.messages(fitting, sayingTogether: SaidWords(text))
      guard !found.isEmpty else { continue }
      taken[tab, default: Taken(conversation: rows.conversation)].rows.insert(entry.row)
      messages.removeAll { found.contains($0.id) }
      shown += found
    }
    for index in messages.indices
    where messages[index].tab == tab && messages[index].phase == .returned && !messages[index].isFor(rows.conversation)
    {
      messages[index].phase = .unknown(.movedOn)
    }
    return shown
  }

  private static func messages(_ messages: [SentMessage], sayingTogether row: SaidWords) -> [SentMessage.ID] {
    if let whole = messages.first(where: { SaidWords($0.text) == row }) { return [whole.id] }
    var (rest, found) = (row, [SentMessage.ID]())
    for message in messages {
      guard let after = rest.dropping(SaidWords(message.text)) else { continue }
      (rest, found) = (after, found + [message.id])
      if rest.isEmpty { return found }
    }
    return []
  }
}

extension SentMessage {
  private var sessionID: Substring { conversation.prefix { $0 != ":" } }

  func isFor(_ shown: String) -> Bool { sessionID == shown.prefix { $0 != ":" } }

  /// A conversation without a file yet is named after its session alone, and its first message makes the file.
  fileprivate func canBe(_ row: Int64, in shown: String) -> Bool {
    if conversation == shown { return row >= after }
    return isFor(shown) && !conversation.contains(":")
  }
}

extension ChatLine {
  init(_ message: SentMessage, mayGoAgain: Bool) {
    self.init(id: "sent-\(message.id)", kind: .sent(message, mayGoAgain: mayGoAgain))
  }
}

extension ChatContent {
  /// The conversation with the messages it doesn't show yet after it.
  func with(_ messages: [ChatLine]) -> ChatContent {
    guard !messages.isEmpty, place == .lines || place == .empty else { return self }
    var content = self
    content.lines += messages.map { message in
      var message = message
      message.offersTerminal = planLine == nil
      return message
    }
    content.place = .lines
    return content
  }
}

/// The words of a message as Claude's file has them: it alters spaces, and leaves invisible characters out.
private struct SaidWords: Equatable {
  private var characters: Substring

  init(_ text: String) {
    let kept = text.unicodeScalars.filter { scalar in
      let properties = scalar.properties
      return !properties.isWhitespace && !properties.isDefaultIgnorableCodePoint
        && properties.generalCategory != .control && properties.generalCategory != .format
    }
    characters = Substring(String(String.UnicodeScalarView(kept)))
  }

  var isEmpty: Bool { characters.isEmpty }

  func dropping(_ start: SaidWords) -> SaidWords? {
    guard !start.isEmpty, characters.hasPrefix(start.characters) else { return nil }
    var rest = self
    rest.characters = characters.dropFirst(start.characters.count)
    return rest
  }
}
