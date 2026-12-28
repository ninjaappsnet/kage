import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct MessageBoxLateRestTests {
  @Test(arguments: [TypingPhone.Shown.first, .second])
  func puttingTheKeyboardAwayAgainStartsTheWholeTime(_ shown: TypingPhone.Shown) async throws {
    let (phone, ends) = try await Self.phone()
    let tab = try #require(phone.phone.tab(shown))
    await phone.phone.send(.projects(.messageBox(.keyboardPutAway(phone.tab))))
    ends.keep()
    await phone.phone.waitForConnections(ChatAnswerPresenter.settling)
    try #require(ends.kept.count == 1 && phone.state.restingBox == phone.tab)
    ends.comeBehind(Self.isPutAway)
    await phone.phone.send(.projects(.messageBox(.keyboardPutAway(tab))))
    try #require(ends.heard == 1 && ends.kept.isEmpty, "the end of the time before didn't arrive")
    await Self.rests(tab, in: phone)
  }

  @Test(arguments: [TypingPhone.Shown.first, .second])
  func theNewerTimeCountsAlsoWhenTheOlderBeginsAfterIt(_ shown: TypingPhone.Shown) async throws {
    let (phone, ends) = try await Self.phone()
    let tab = try #require(phone.phone.tab(shown))
    ends.holdBack(Self.isPutAway)
    await phone.phone.after {
      for tab in [phone.tab, tab] { phone.phone.store.send(.projects(.messageBox(.keyboardPutAway(tab)))) }
    }
    await phone.phone.after { ends.letBegin() }
    await Self.rests(tab, in: phone)
  }

  private static func phone() async throws -> (ChatSendPhone, LateEnds) {
    let ends = LateEnds { if case .projects(.messageBox(.rested)) = $0 { true } else { false } }
    let phone = try ChatSendPhone(ends: ends)
    await phone.arrive()
    return (phone, ends)
  }

  private static func isPutAway(_ action: AppFeature.Action) -> Bool {
    if case .projects(.messageBox(.keyboardPutAway)) = action { true } else { false }
  }

  private static func rests(_ tab: ProjectsFeature.OpenTab, in phone: ChatSendPhone) async {
    #expect(phone.state.restingBox == tab, "its buttons take a tap at once")
    await phone.phone.waitForConnections(ChatAnswerPresenter.settling - .milliseconds(1))
    #expect(phone.state.restingBox == tab, "its buttons take a tap after 699 ms")
    await phone.phone.waitForConnections(.milliseconds(1))
    #expect(phone.state.restingBox == nil, "its buttons are off after 700 ms")
  }
}
