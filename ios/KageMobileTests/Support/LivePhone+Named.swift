import Foundation
import Testing

@testable import KageMobileKit

extension LivePhone {
  var named: FilesFeature.State? { store.withState { $0.projects.named } }
  var namedContent: FilePageContent? {
    named.flatMap { named in named.pages.last.map { FilePageContent($0, in: named) } }
  }

  /// Opens a path as a tap below the message does that says `words`.
  func tap(_ path: String, in claude: FakeClaude, saying words: String, within seconds: Double = 20) async throws {
    let arrived = await becomes { self.chatTexts.contains { $0.contains(words) } }
    try #require(arrived, "the message isn't there: \(chatTexts)")
    let line = try #require(chat?.lines.last { $0.text.contains(words) })
    let conversation = try #require(connection?.chat.rows?.conversation)
    let file = DeviceNamedFile(conversation: conversation, entry: line.id, path: path)
    let tab = ProjectsFeature.OpenTab(mac: mac.id, tab: claude.session.tab)
    store.send(.projects(.namedFileTapped(.init(tab: tab, session: claude.session.name, file: file))))
    try await namedSettles(within: seconds)
  }

  func send(named action: FilesFeature.Action) async throws {
    store.send(.projects(.named(.presented(action))))
    try await namedSettles()
  }

  func goBack() { store.send(.projects(.named(.dismiss))) }

  private func namedSettles(within seconds: Double = 20) async throws {
    let isSettled = await becomes(within: seconds) {
      guard let page = self.named?.pages.last else { return false }
      return page.request == nil && (page.shown != nil || page.problem != nil)
    }
    try #require(isSettled, "nothing opened: \(String(describing: namedContent))")
  }
}
