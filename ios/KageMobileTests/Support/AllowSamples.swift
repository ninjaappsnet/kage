import Foundation

@testable import KageMobileKit

/// Made-up commands of Kage's hook.
enum AllowSamples {
  static let whole = ClaudeCommand(
    text: "rm -rf build\n  && make \u{202E}tset", folder: "/Users/someone/project", description: "List\u{200B} files",
    timeLimit: 120_000, runsInBackground: true, leavesTheSandbox: true)
  static let short = ClaudeCommand(text: "ls -l", folder: "/Users/someone/project")

  static var long: ClaudeCommand {
    ClaudeCommand(
      text: (1...150).map { "echo step \($0)" }.joined(separator: "\n"), folder: "/Users/someone/project",
      description: "Print the steps")
  }

  static func request(_ number: Int, _ command: ClaudeCommand = short) -> ClaudeRequest {
    ClaudeRequest(id: AnswerSamples.request(number).id, command: command)
  }
}

extension ChatAnswerPhone {
  func showButton(by view: UUID = view) async {
    guard let id = card?.request.id else { return }
    await send(.buttonShown(id, view: view))
  }

  func hideButton(by view: UUID = view) async {
    guard let id = card?.request.id else { return }
    await send(.buttonHidden(id, view: view))
  }

  /// The card and its last line with the buttons have been on the screen long enough to take a tap.
  func settleWhole() async {
    await show()
    await showButton()
    await phone.waitForConnections(ChatAnswerPresenter.settling)
  }

  func tapAllow() async {
    await send(.allowTapped)
    await chat.acceptTyping()
  }

  func tapDeny() async {
    await send(.denyTapped)
    await chat.acceptTyping()
  }

  var decisions: [ClaudeDecision?] { sent.map(\.decision) }
}
