import Foundation

/// What the box for a folder's new conversation shows.
struct ChatStartContent: Equatable {
  var folder: String
  var mac: String
  /// The accounts to pick from, none while there is only one.
  var accounts: [MacSnapshot.ClaudeAccount]
  var account: String?
  /// An attempt that may have left a tab goes on in it, with the account it has.
  var mayPickAccount: Bool
  var text: String
  var notice: ChatSendState.Notice?
  var isOpening: Bool
  var maySend: Bool

  init?(_ state: ProjectsFeature.State, _ place: MacWorktree) {
    guard let start = state.chatStart.starts[place], let connection = state.macs[id: place.mac] else { return nil }
    let accounts = connection.snapshot?.claudeAccounts ?? []
    folder = state.reported(place)?.name ?? "this folder"
    mac = connection.shownName
    self.accounts = accounts.count >= 2 ? accounts : []
    account = state.account(for: place)
    mayPickAccount = start.mayPickAccount
    text = start.text
    notice = start.notice
    isOpening = start.isOpening
    maySend = start.phase == .writing && connection.phase == .connected && !start.text.allSatisfy(\.isWhitespace)
  }
}

extension ProjectsFeature.State {
  /// The account a new Claude in the folder gets: the picked one, else the one the Mac itself would use.
  func account(for place: MacWorktree) -> String? {
    chatStart.starts[place]?.account ?? reported(place)?.newTabClaudeAccountID
  }
}
