import Foundation
import Testing

@testable import KageMobileKit

/// What the live connection asks of the Mac's own gate and of the Kage behind it.
extension ChatAllowOldAppTests {
  @Test(.timeLimit(.minutes(2)), arguments: [false, true])
  func theLiveConnectionAsksForCommandsOnlyWhenItIsTold(_ listsCommands: Bool) async throws {
    let session = try await LiveSession(writing: [])
    defer { session.removeTab() }
    let phone = try await PairedPhone.paired()
    let link = try await MacLink.open(phone.mac.endpoint, key: phone.keys.view.signingKey)
    var lists = link.requests(session.name, listsCommands, false, false, false, false).makeAsyncIterator()
    let list = try await lists.next()
    #expect(list == ClaudeRequestList())
    let asked = try AskedOfKage().requests.filter {
      $0["query"] as? String == "claude-requests"
        && ($0["surfaceID"] as? String)?.uppercased() == session.name.dropFirst("supa-".count).uppercased()
    }
    #expect(!asked.isEmpty)
    #expect(asked.allSatisfy { ($0["commands"] as? String == "1") == listsCommands }, "\(asked)")
    await link.close()
    try await session.end()
  }
}
