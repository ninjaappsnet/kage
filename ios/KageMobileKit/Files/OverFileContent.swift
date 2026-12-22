import ComposableArchitecture

extension DevicePathInText {
  static func obstacle(of path: String) -> String? {
    written(path) == nil ? "The path can't be inserted, because Claude could read this name as something else." : nil
  }
}

/// What stands between a file Claude named and the box under it, as the chat below would show it.
struct OverFileContent: Equatable {
  enum News: Equatable {
    case asks
    case otherConversation(String)
    case status(String)

    var text: String {
      switch self {
      case .asks: "Claude asks you something. Answer it in the chat."
      case .otherConversation(let text), .status(let text): text
      }
    }
  }

  var news: News?
  var notice: ChatSendState.Notice?
  var messages: [SentMessage]
  var isSent: Bool
  var pathObstacle: String?
  var canSend: Bool

  var isQuiet: Bool { news == nil && notice == nil && messages.isEmpty && !isSent && pathObstacle == nil }

  init(_ projects: ProjectsFeature.State, over file: FilesFeature.NamedFile) {
    let obstacle = projects.sayObstacle(over: file)
    let status = projects.macs[id: file.tab.mac].flatMap { ChatContent($0).status }
    notice = projects.chatSend.notices[file.tab]
    messages = projects.chatSend.messages(in: file.tab)
    isSent = projects.named?.saysSent == true
    pathObstacle = projects.named.flatMap { DevicePathInText.obstacle(of: $0.openPath) }
    canSend = obstacle == nil && projects.canSendMessage(in: file.tab)
    if projects.claudeAsks(in: file.tab) {
      news = .asks
    } else if let obstacle {
      news = notice?.text.hasSuffix(obstacle) == true ? nil : .otherConversation(obstacle)
    } else if let status, status.offersTerminal, notice?.offersTerminal != true {
      news = .status(status.text)
    }
  }
}

extension ProjectsFeature.State {
  /// Something waits for the person's answer, in the chat's card or in the terminal.
  fileprivate func claudeAsks(in tab: ProjectsFeature.OpenTab) -> Bool {
    if chatAnswer.card(in: tab)?.isLive == true || chatAnswer.waiting(in: tab) != nil { return true }
    let agents = macs[id: tab.mac]?.snapshot?.tab(tab.tab)?.claudeAgents ?? []
    return agents.contains { $0.activity == .awaitingInput }
  }
}

extension FilesFeature.State {
  /// The path a message names, nil for the files of a worktree.
  var namedFile: FilesFeature.NamedFile? {
    guard let tab, case .named(let session, let file) = source else { return nil }
    return FilesFeature.NamedFile(tab: tab, session: session, file: file)
  }

  /// The file or folder on screen.
  var openPath: String { (path.last ?? root).path }
}
