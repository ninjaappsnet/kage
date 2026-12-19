import Foundation
import Testing

@testable import KageMobileKit

extension LivePhone {
  var named: FilesFeature.State? { store.withState { $0.projects.named } }
  var namedContent: FilePageContent? {
    named.flatMap { named in named.pages.last.map { FilePageContent($0, in: named) } }
  }

  /// Opens a path as a tap below the message does that says `words`. The Mac has to have sent it with that message,
  /// unless the test asks for one it didn't.
  func tap(
    _ path: String, in claude: FakeClaude, saying words: String, isSent: Bool = true, within seconds: Double = 20
  ) async throws {
    let arrived = await becomes { self.chatTexts.contains { $0.contains(words) } }
    try #require(arrived, "the message isn't there: \(chatTexts)")
    let line = try #require(chat?.lines.last { $0.text.contains(words) })
    try #require(line.files.contains { $0.path == path } == isSent, "the Mac sent \(line.files.map(\.path))")
    let named = try #require(store.withState { $0.projects.file(path, namedBy: line.id) })
    #expect(named.session == claude.session.name)
    store.send(.projects(.namedFileTapped(named)))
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
