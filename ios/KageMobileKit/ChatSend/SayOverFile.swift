import ComposableArchitecture

/// Writing to Claude over a file that a message of its conversation names, modelled in
/// formal/ios-named-reply/Reply.tla.
extension ProjectsFeature.State {
  /// The tab's chat is on screen, or lies right under a file it names.
  func showsChat(of tab: ProjectsFeature.OpenTab) -> Bool {
    openTab == tab && macs[id: tab.mac]?.face(of: tab.tab) == .chat
  }

  func hasMessageBox(in tab: ProjectsFeature.OpenTab) -> Bool {
    guard let mac = macs[id: tab.mac] else { return false }
    return mac.chat.rows != nil || mac.isStartedChat(tab.tab) || drafts[tab]?.isEmpty == false
  }

  /// A tap on Send counts only from what lies on top: this file, or the chat when no file is open.
  func takesSend(over file: FilesFeature.NamedFile?, in tab: ProjectsFeature.OpenTab) -> Bool {
    named?.namedFile == file && (file == nil || file?.tab == tab)
  }

  /// Why nothing can be sent over the file: what is written there answers the conversation the file was named in.
  func sayObstacle(over file: FilesFeature.NamedFile) -> String? {
    guard let shown = macs[id: file.tab.mac]?.shownRows(of: file.tab.tab)?.conversation else {
      return "The chat this file belongs to isn't shown any more."
    }
    return shown == file.file.conversation
      ? nil : "The conversation changed since this file was opened. Send it from the chat."
  }

  /// A message that waits for Face ID or its connection is looked at once more before it goes.
  var overFileObjections: [TypingAction.ID: String] {
    guard let waiting = typing.waiting, let file = chatSend.message(waiting.id)?.over,
      let obstacle = sayObstacle(over: file)
    else { return [:] }
    return [waiting.id: obstacle]
  }
}

extension ChatSendState.Notice {
  /// Sending it again over the file would never help, which stays with its conversation.
  var overAFile: Self {
    var notice = self
    notice.text = text.replacing("Send it again to say it there.", with: "Send it from the chat to say it there.")
    return notice
  }
}
