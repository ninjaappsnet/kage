import AVKit
import Testing
import UIKit

@testable import KageMobileKit

/// What stands where the keys stood takes no tap for 0.7 s after the app put the keyboard away.
extension ChatSideGivesWayTests {
  private static let lost = "May have arrived. The connection closed before the Mac answered."

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func everyButtonOfTheBarBesideAReasonIsOffForAMoment() async throws {
    let card = try await ShownCard.chat(saying: .nothing)
    try await card.list([], waiting: ClaudeWaiting(kind: .permission, words: "Bash"))
    try await card.writesOnItsSide { written in
      await written.write("Shorter, please")
      try await written.comesBack(card, because: .said(.notTyped(.promptUnreadable)))
      try await written.expectsNoTapForAMoment(card, ["Send": 1, "Open Terminal": 2])
    }
  }

  @Test(
    .timeLimit(.minutes(2)), .onAPhone, arguments: [UIContentSizeCategory.extraExtraExtraLarge, .accessibilityLarge])
  func besideACardTheBoxsButtonsAreOffForAMoment(_ size: UIContentSizeCategory) async throws {
    let card = try await ShownCard.chat(saying: .nothing, size)
    try await card.list([AllowSamples.request(1)])
    try #require(await card.reader.finds("Allow Once") != nil)
    try await card.writesOnItsSide { written in
      await written.write("one\ntwo\nthree\nfour")
      try await written.comesBack(card, because: .said(.notTyped(.promptUnreadable)))
      try await written.expectsNoTapForAMoment(card, ["Send": 1, "Open Terminal": 1])
    }
  }

  @Test(
    .timeLimit(.minutes(2)), .onAPhone, arguments: [false, true], [UIContentSizeCategory.large, .extraExtraExtraLarge])
  func aMessageInDoubtTakesNoTapForAMoment(_ isOverAFile: Bool, _ size: UIContentSizeCategory) async throws {
    let looks = { (card: ShownCard, written: WrittenIn) async throws in
      await written.write("hello there")
      try #require(await written.window.becomes { !written.isOff("Send") })
      try #require(written.element("Send")?.accessibilityActivate() == true)
      try #require(await card.chat.goesOut())
      card.app.typing.end()
      let tab = try #require(card.app.state.projects.openTab)
      try #require(
        await written.window.becomes { card.app.state.projects.chatSend.messages(in: tab).first?.doubt == Self.lost })
      try await written.takesTheKeyboard()
      await written.write("one\ntwo\nthree\nfour")
      try await written.comesBack(card, because: .long)
      try await written.expectsNoTapForAMoment(card, ["Send Again": 1, "Remove": 1, "Open Terminal": 1])
    }
    if isOverAFile {
      try await ShownCard.overAFile(size) { try await looks($0, $1) }
    } else {
      let card = try await ShownCard.chat(saying: .nothing, size)
      try await card.writesOnItsSide { try await looks(card, $0) }
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func theArrowTakesNoTapForAMoment() async throws {
    let card = try await Arrow.whereTheReaderIsFurtherUp(.large)
    try await card.writesOnItsSide { written in
      await written.write("one\ntwo\nthree\nfour")
      try await written.comesBack(card, because: .long) { try Arrow.readsFurtherUp(card) }
      try await written.expectsNoTapForAMoment(card, [Arrow.label: 1])
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone)
  func theFilesAMessageNamesTakeNoTapForAMoment() async throws {
    var talk = ChatPages.talk(2)
    talk.names = [2: ["/tmp/notes.txt"]]
    let card = try await ShownCard(showing: talk.page(1...2), answering: .withPlans())
    try card.fillsTheScreen()
    try await card.writesOnItsSide { written in
      await written.write("one\ntwo\nthree\nfour")
      try await written.comesBack(card, because: .long)
      try await written.expectsNoTapForAMoment(card, ["notes.txt": 1])
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: [NamedPage.folder, .failed])
  func whatAFilesPageHoldsTakesNoTapForAMoment(_ page: NamedPage) async throws {
    try await ShownCard.overAFile(holding: page) { card, written in
      await written.write("one\ntwo\nthree\nfour")
      try await written.comesBack(card, because: .said(.notTyped(.promptUnreadable)))
      try await written.expectsNoTapForAMoment(card, [page == .folder ? "note 1.txt" : "Try Again": 1])
    }
  }

  @Test(.timeLimit(.minutes(2)), .onAPhone, arguments: [NamedPage.picture, .video])
  func aPictureAndAVideoTakeNoTapForAMoment(_ page: NamedPage) async throws {
    try await ShownCard.overAFile(holding: page) { card, written in
      await written.write("one\ntwo\nthree\nfour")
      try await written.comesBack(card, because: .said(.notTyped(.promptUnreadable)))
      try #require(await written.seesTheKeyboardGo(), "the keyboard stays: \(written.places)")
      await written.rests()
      let room = try written.roomOfTheContents(card)
      try #require(room > 40, "the page has \(room) points, \(written.places)")
      #expect(try !written.contentsTakeATap(), "at once")
      await card.app.clock.advance(by: .milliseconds(699))
      await card.passes()
      #expect(try !written.contentsTakeATap(), "after 699 ms")
      await card.app.clock.advance(by: .milliseconds(1))
      let isOn = await written.window.becomes(within: 3) { (try? written.contentsTakeATap()) == true }
      #expect(isOn, "off after 700 ms")
    }
  }
}

extension WrittenIn {
  private func buttons(_ name: String) -> [NSObject] {
    AccessibilityClient.elements(in: page).filter {
      $0.accessibilityTraits.contains(.button) && $0.accessibilityLabel?.contains(name) == true
    }
  }

  /// Between the title bar and the reason above the message box.
  fileprivate func roomOfTheContents(_ card: ShownCard) throws -> CGFloat {
    let reason = try #require(card.app.state.projects.chatSend.notices.values.first)
    return try #require(says(reason.text)).accessibilityFrame.minY - titleBar().maxY
  }

  /// A finger in the middle of the picture or the video, right under the title bar.
  fileprivate func contentsTakeATap() throws -> Bool {
    let bar = try titleBar()
    let hit = window.window.hitTest(CGPoint(x: bar.midX, y: bar.maxY + 20), with: nil)
    return sequence(first: hit as UIResponder?, next: { $0?.next }).contains { responder in
      responder is ImageScrollView || responder is AVPlayerViewController
    }
  }

  /// Every button of each name, of which there are at least so many. What scrolls goes on scrolling.
  fileprivate func expectsNoTapForAMoment(_ card: ShownCard, _ names: [String: Int]) async throws {
    try #require(await seesTheKeyboardGo(), "the keyboard stays: \(places)")
    for (name, count) in names {
      let areThere = await window.becomes(within: 3) { buttons(name).count >= count }
      let labels = AccessibilityClient.elements(in: page).compactMap(\.accessibilityLabel)
      try #require(areThere, "\(buttons(name).count) of \(name): \(labels)")
    }
    await rests()
    let isOff = { (button: NSObject) in button.accessibilityTraits.contains(.notEnabled) }
    func expectsAllOff(_ when: String) {
      for name in names.keys.sorted() {
        let takers = buttons(name).filter { !isOff($0) }.map(\.accessibilityFrame)
        #expect(takers.isEmpty, "\(name) takes a tap \(when) at \(takers)")
      }
      for scroll in page.all(UIScrollView.self) where scroll.contentSize.height > scroll.bounds.height + 1 {
        #expect(scroll.isScrollEnabled && scroll.isUserInteractionEnabled, "\(type(of: scroll)) doesn't scroll \(when)")
      }
    }
    expectsAllOff("at once")
    await card.app.clock.advance(by: .milliseconds(699))
    await card.passes()
    expectsAllOff("after 699 ms")
    await card.app.clock.advance(by: .milliseconds(1))
    for name in names.keys.sorted() {
      let areOn = await window.becomes(within: 3) { !buttons(name).isEmpty && buttons(name).allSatisfy { !isOff($0) } }
      #expect(areOn, "\(name) is off after 700 ms")
    }
  }
}
