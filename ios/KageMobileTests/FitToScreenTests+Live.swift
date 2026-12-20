import Foundation
import Testing

@testable import KageMobileKit

extension FitToScreenTests {
  private static let first = TerminalSize(rows: 30, columns: 50)
  private static let turned = TerminalSize(rows: 20, columns: 64)

  @Test(.timeLimit(.minutes(2)), arguments: [true, false])
  func onTheMacTheSessionTakesTheSizeOnceAndKeepsItUntilTheMacIsTypedIn(isOpenOnTheMac: Bool) async throws {
    let session = try await LiveSession(columns: 100, rows: 40, writing: [Data("question?".utf8)])
    defer { session.removeTab() }
    if !isOpenOnTheMac { _ = try await session.report(detach: true) }
    let paired = try await PairedPhone.paired()
    let phone = try LivePhone(paired)
    phone.open(session.tab)
    try #require(await phone.isReadyToType())
    let tab = ProjectsFeature.OpenTab(mac: paired.mac.id, tab: session.tab)

    phone.send(.fitTapped(tab, Self.first))
    #expect(await session.hasSize(Self.first))
    #expect(await phone.follows(Self.first), "the screen shown didn't follow the new size")
    #expect(phone.type("1"))
    #expect(await session.hasReceived(Data("1".utf8)))
    phone.send(.fitTapped(tab, Self.turned))
    #expect(await session.hasSize(Self.turned))
    #expect(await phone.follows(Self.turned))
    phone.send(.lockTapped)
    #expect(try await phone.shows(await session.write(Data("after locking".utf8))))
    #expect(phone.alertTitle == nil)
    let fitted = [Self.first, Self.turned].map(\.asColumnsAndRows)
    #expect(try await session.report().sizesTaken == fitted)
    if isOpenOnTheMac {
      #expect(try await session.type(Data("2".utf8)) == Data("12".utf8), "fitting typed something")
      #expect(
        await session.hasSize(TerminalSize(rows: 40, columns: 100)), "typing on the Mac didn't bring its size back")
    }
    await phone.leave()
    try await session.end()
  }
}

extension LivePhone {
  func follows(_ size: TerminalSize) async -> Bool {
    await becomes {
      let picture = self.screen.picture()
      return picture.columns == size.columns && picture.sessionRows == size.rows
    }
  }
}
