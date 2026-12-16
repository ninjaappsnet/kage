import Foundation
import Testing

@testable import KageMobileKit

extension NewTabTests {
  private struct Case: Sendable, CustomTestStringConvertible {
    var kind: NewTabKind
    var title: String
    var testDescription: String { title }
  }

  nonisolated private static let cases = [
    Case(kind: .shell, title: "zsh"), Case(kind: .claude, title: "claude"),
    Case(kind: .claudeAccount("personal"), title: "claude"),
  ]

  @Test(.timeLimit(.minutes(3)), arguments: cases)
  private func onTheMacTheNewTabIsMadeInTheWorktreeAndListedByTheNextSnapshot(_ made: Case) async throws {
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    try #require(await phone.hasSnapshot())
    let worktree = try #require(phone.worktree)
    let before = phone.tabs.map(\.id)
    let asked = try AskedOfKage().deeplinks.count
    phone.send(.newTapped(paired.mac.id, worktree: worktree, made.kind))
    let arrived = await phone.becomes { phone.tabs.count > before.count }
    let tab = phone.tabs.first { !before.contains($0.id) }
    defer { tab.map { try? KageE2E().removeTab($0.id) } }
    try #require(arrived, "no new tab was listed")
    #expect(tab?.title == made.title)
    let kage = try AskedOfKage()
    let link = try #require(kage.deeplinks.dropFirst(asked).first { $0.contains("/tab/new") })
    #expect(link.contains("id=\(tab?.id ?? "?")"))
    #expect(link.contains("input=claude") == (made.kind != .shell))
    if case .claudeAccount(let account) = made.kind {
      let assigned = kage.claudeTabRequests().last
      #expect(assigned?["accountID"] as? String == account)
      #expect(assigned?["tabID"] as? String == tab?.id)
    }
    #expect(phone.store.withState { $0.projects.openTab } == nil, "opened by itself")
    #expect(phone.alertTitle == nil, "\(String(describing: phone.alertMessage))")
    await phone.leave()
  }
}
