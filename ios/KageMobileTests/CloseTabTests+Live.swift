import Foundation
import Testing

@testable import KageMobileKit

extension CloseTabTests {
  @Test(.timeLimit(.minutes(3)))
  func onTheMacCloseGoesOutOnlyAfterTheConfirmationAndTheTabLeavesTheList() async throws {
    let bench = try KageE2E()
    let id = try bench.addTab("closable")
    defer { bench.removeTab(id) }
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    let tab = ProjectsFeature.OpenTab(mac: paired.mac.id, tab: id)
    try #require(await phone.becomes { phone.tabs.contains { $0.id == id } })
    phone.send(.closeTapped(tab))
    #expect(phone.alertTitle == "Close closable?")
    let closedEarly = await phone.becomes(within: 8) {
      ((try? AskedOfKage())?.tabRequests("close", of: id).count ?? 0) > 0
    }
    #expect(!closedEarly, "closed before the confirmation")
    phone.confirmClose(tab)
    #expect(await phone.becomes { !phone.tabs.contains { $0.id == id } }, "the tab is still listed")
    let closed = try AskedOfKage().tabRequests("close", of: id)
    #expect(closed.count == 1)
    #expect(closed.first?["tabID"] as? String == id)
    #expect(phone.alertTitle == nil)
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(3)))
  func onTheMacARefusedCloseSaysWhyAndTheTabStaysListed() async throws {
    let bench = try KageE2E()
    let id = try bench.addTab("stubborn")
    defer { bench.removeTab(id) }
    try bench.failNext("close", of: id, saying: "The tab is busy.")
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    let tab = ProjectsFeature.OpenTab(mac: paired.mac.id, tab: id)
    try #require(await phone.becomes { phone.tabs.contains { $0.id == id } })
    phone.send(.closeTapped(tab))
    phone.confirmClose(tab)
    #expect(await phone.becomes { phone.alertTitle == "Couldn't Close Tab" })
    #expect(phone.alertMessage == "The tab is busy.")
    #expect(phone.tabs.contains { $0.id == id })
    await phone.leave()
  }

  @Test(.timeLimit(.minutes(3))) @MainActor
  func closingTheTabOnScreenEndsItsSessionWithoutAnErrorAndLeavesTheScreen() async throws {
    let session = try await LiveSession(writing: [Data("working\r\n".utf8)])
    defer { session.removeTab() }
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    try #require(await phone.unlocksTyping())
    let tab = ProjectsFeature.OpenTab(mac: paired.mac.id, tab: session.tab)
    phone.send(.closeTapped(tab))
    #expect(phone.alertTitle == "Close live?")
    phone.confirmClose(tab)
    #expect(await phone.becomes { !phone.tabs.contains { $0.id == session.tab } }, "the tab is still listed")
    let failed = await phone.becomes(within: 10) { phone.alertTitle != nil }
    #expect(!failed, "\(phone.alertTitle ?? ""): \(phone.alertMessage ?? "")")
    #expect(try AskedOfKage().tabRequests("close", of: session.tab).count == 1)
    await phone.leave()
  }
}
