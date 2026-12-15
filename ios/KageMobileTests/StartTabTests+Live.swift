import Foundation
import Testing

@testable import KageMobileKit

extension StartTabTests {
  @Test(.timeLimit(.minutes(3)))
  func onTheMacStartingATabWithoutASessionShowsItsSessionOnceItRuns() async throws {
    let session = try await LiveSession(writing: [Data("question?".utf8)])
    try session.showTab(isRunning: false)
    defer { session.removeTab() }
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    let shown = ProjectsFeature.OpenTab(mac: paired.mac.id, tab: session.tab)
    #expect(await phone.becomes { phone.startContent(session.tab)?.phase == .offered })
    let startedEarly = await phone.becomes(within: 12) {
      ((try? AskedOfKage())?.tabRequests("start", of: session.tab).count ?? 0) > 0
    }
    #expect(!startedEarly, "started without a tap")
    phone.send(.startTapped(shown))
    #expect(try await phone.shows(await session.lines()))
    #expect(phone.startContent(session.tab) == nil)
    let started = try AskedOfKage().tabRequests("start", of: session.tab)
    #expect(started.count == 1)
    #expect(started.first?["tabID"] as? String == session.tab)
    await phone.leave()
    try await session.end()
  }

  @Test(.timeLimit(.minutes(3)))
  func onTheMacARefusedStartShowsTheMacsReasonAndRetryStartsIt() async throws {
    let session = try await LiveSession(writing: [Data("question?".utf8)])
    try session.showTab(isRunning: false)
    defer {
      session.removeTab()
      try? KageE2E().removeTab(session.tab)
    }
    let bench = try KageE2E()
    try bench.failNext("start", of: session.tab, saying: "The tab's session didn't start.")
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    #expect(await phone.becomes { phone.startContent(session.tab)?.phase == .offered })
    let shown = ProjectsFeature.OpenTab(mac: paired.mac.id, tab: session.tab)
    phone.send(.startTapped(shown))
    #expect(
      await phone.becomes { phone.startContent(session.tab)?.phase == .failed("The tab's session didn't start.") },
      "\(String(describing: phone.startContent(session.tab)))")
    let askedAgain = await phone.becomes(within: 12) {
      ((try? AskedOfKage())?.tabRequests("start", of: session.tab).count ?? 0) > 1
    }
    #expect(!askedAgain, "asked again without a tap")
    bench.succeedNext("start", of: session.tab)
    phone.send(.startTapped(shown))
    #expect(try await phone.shows(await session.lines()))
    #expect(try AskedOfKage().tabRequests("start", of: session.tab).count == 2)
    await phone.leave()
    try await session.end()
  }
}
