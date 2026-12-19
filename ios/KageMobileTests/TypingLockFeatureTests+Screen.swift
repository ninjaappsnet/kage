import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import KageMobile
@testable import KageMobileKit

extension TypingLockFeatureTests {
  @Test
  func aPhotoPickerOverTheSessionLocksNothingUntilTheAppLeavesTheScreen() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    await phone.send(.scenePhaseChanged(.inactive))
    #expect(phone.content.isReady)
    #expect(phone.typing.isInUse)
    await phone.send(.scenePhaseChanged(.active))
    #expect(phone.content.isReady)
    #expect(phone.biometrics.asked == 1)

    await phone.send(.scenePhaseChanged(.inactive))
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.content.lock == .locked)
    #expect(phone.state.root == .locked)
    #expect(phone.typing.connection?.isToldToClose == true)
    await phone.choosePhotos([ChosenImage { Data([0xFF, 0xD8, 0xFF]) }])
    #expect(phone.typing.uploads.isEmpty)
  }

  @Test
  func eachTabKeepsItsDraftUntilItsMacIsForgotten() async throws {
    let phone = try TypingPhone()
    await phone.arrive()
    let (first, mini) = (try #require(phone.tab(.first)), try #require(phone.tab(.mini)))
    await phone.send(.projects(.draftChanged(first, "for Studio")))
    await phone.send(.projects(.draftChanged(mini, "for mini")))
    await phone.send(.scenePhaseChanged(.background))
    #expect(phone.state.projects.drafts == [first: "for Studio", mini: "for mini"])
    await phone.send(.projects(.draftChanged(mini, "")))
    #expect(phone.state.projects.drafts == [first: "for Studio"])
    await phone.send(.projects(.draftChanged(mini, "again")))
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    #expect(phone.state.projects.drafts == [mini: "again"])
    await phone.send(.projects(.draftChanged(first, "too late")))
    #expect(phone.state.projects.drafts == [mini: "again"])
  }

  @Test
  func writingAMessageIsUseThoughNothingIsSentYet() async throws {
    let phone = try TypingPhone()
    await phone.arriveReady()
    let tab = try #require(phone.tab(.first))
    for draft in ["a", "a long", "a long message"] {
      await phone.wait(.seconds(240))
      await phone.send(.projects(.draftChanged(tab, draft)))
    }
    #expect(phone.content.isReady, "locked while a message is written")
    phone.suspend(for: TypingPhone.fiveMinutes)
    await phone.send(.projects(.draftChanged(tab, "too late")))
    #expect(phone.content.lock == .locked, "writing after the five minutes renews them")
    #expect(phone.biometrics.asked == 1)
    #expect(phone.state.projects.drafts == [tab: "too late"])
    #expect(phone.problems == [])
  }

  @Test(arguments: [
    (CGSize(width: 402, height: 700), UIContentSizeCategory.large, 45...55),
    (CGSize(width: 1032, height: 1200), .large, 125...140),
    (CGSize(width: 402, height: 700), .accessibilityExtraExtraExtraLarge, 40...40),
  ])
  func aSessionIsAskedToFillTheScreen(area: CGSize, text: UIContentSizeCategory, columns: ClosedRange<Int>) {
    let traits = UITraitCollection {
      $0.preferredContentSizeCategory = text
      $0.displayScale = 3
    }
    let size = TerminalSize(filling: area, traits)
    #expect(columns.contains(size.columns), "\(size)")
    let shown = TerminalLayout.fitting(
      columns: size.columns, width: area.width, displayScale: 3,
      largestFontSize: UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize)
    #expect(CGFloat(size.rows) * shown.cell.height <= area.height)
    #expect(CGFloat(size.rows + 1) * shown.cell.height > area.height)
    #expect(CGFloat(size.columns) * shown.cell.width <= area.width + 0.5)
  }

  @Test
  func anAreaWithHardlyAnyRoomStillGetsAUsableSize() {
    let size = TerminalSize(filling: CGSize(width: 874, height: 20), .current)
    #expect(size.rows == TerminalSize.fewestRows)
    #expect(size.columns > TerminalSize.fewestColumns)
  }

  @Test(.timeLimit(.minutes(1)))
  func theSessionScreenTypesAtOnceLocksAndUnlocks() async throws {
    let phone = try TypingPhone(isHosted: true)
    let window = try ShownWindow(KageMobileApp.content(phone.store).environment(\.scenePhase, .active))
    let reader = AccessibilityClient(window)
    #expect(await window.becomes { phone.biometrics.isAsking })
    await phone.after { phone.biometrics.succeed() }
    await phone.connectViews()
    await phone.show(.first)
    await phone.openTyping()
    let lock = try #require(await reader.finds("Lock Typing"), "\(reader.labels)")
    #expect(lock.accessibilityActivate())
    await phone.after { phone.typing.end() }
    let unlock = try #require(await reader.finds("Unlock Typing"), "\(reader.labels)")
    #expect(unlock.accessibilityActivate())
    #expect(await window.becomes { phone.biometrics.isAsking })
    await phone.after { phone.biometrics.succeed() }
    await phone.openTyping()
    #expect(await reader.finds("2")?.accessibilityActivate() == true)
    #expect(phone.typing.texts == ["2"])

    let field = try #require(window.first(ComposeTextView.self))
    field.write("for the first")
    await phone.show(.second)
    #expect(await window.becomes { window.first(ComposeTextView.self)?.text == "" })
    await phone.show(.first)
    #expect(await window.becomes { window.first(ComposeTextView.self)?.text == "for the first" })
    await phone.after { phone.typing.openAttach() }
    #expect(await window.becomes { window.first(ComposeTextView.self)?.send != nil })
    window.first(ComposeTextView.self)?.send?()
    #expect(phone.typing.texts == ["2", "for the first\r"])
    #expect(phone.state.projects.drafts.isEmpty)
    #expect(phone.problems == [])
  }
}

extension ComposeTextView {
  fileprivate func write(_ text: String) {
    self.text = text
    delegate?.textViewDidChange?(self)
  }
}
