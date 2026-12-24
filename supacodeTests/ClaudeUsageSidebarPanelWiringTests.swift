import AppKit
import ConcurrencyExtras
import Foundation
import SwiftUI
import Testing

@testable import supacode

extension ClaudeUsageLoggedOutWordsTests {
  private static let narrowestSidebar: CGFloat = 220
  private static let footerPadding: CGFloat = 12

  private func line(
    _ id: ClaudeAccountID,
    _ name: String,
    _ status: ClaudeAccountsFeature.StatusEntry,
    used: Double? = nil
  ) -> ClaudeUsageAccountLine {
    ClaudeUsageAccountLine(
      account: ClaudeAccount(id: id, name: name, configDirectoryPath: nil),
      weekly: used.map { .init(percentUsed: $0, resetsAt: nil) },
      status: status,
      usageFailure: nil,
      logIn: status == .loaded(ClaudeAuthStatus(loggedIn: false)) ? {} : nil
    )
  }

  private func freeRoomAfterTheLastLine(_ accounts: [ClaudeUsageAccountLine], width: CGFloat) throws -> CGFloat {
    let footer = ClaudeUsageSidebarFooter(accounts: accounts, toggleDetail: {}, hide: {})
    let bitmap = try drawn(footer, width: width)
    let scale = CGFloat(bitmap.pixelsWide) / width
    let lastLine = Int((8 + 14) * scale)
    let rows = (bitmap.pixelsHigh - lastLine)..<(bitmap.pixelsHigh - Int(8 * scale))
    var rightmost = 0
    for row in rows {
      let background = try #require(bitmap.colorAt(x: bitmap.pixelsWide - 1, y: row))
      for column in stride(from: bitmap.pixelsWide - 1, to: rightmost, by: -1)
      where bitmap.colorAt(x: column, y: row) != background {
        rightmost = column
        break
      }
    }
    return width - Self.footerPadding - CGFloat(rightmost) / scale
  }

  private func drawn(_ view: some View, width: CGFloat) throws -> NSBitmapImageRep {
    let host = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true))
    let window = NSWindow(
      contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: 400),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .aqua)
    window.contentView = host
    window.setContentSize(host.fittingSize)
    defer { window.contentView = nil }
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    return bitmap
  }

  @Test func theStateBecomesALinePerAccountAndOnlyTheLoggedOutOneLogsIn() {
    let accounts = [
      ClaudeAccount.main(),
      ClaudeAccount(id: "edrin", name: "edrin", configDirectoryPath: "/tmp/kage-made-up/edrin"),
      ClaudeAccount(id: "work", name: "Work", configDirectoryPath: "/tmp/kage-made-up/work"),
    ]
    let statuses: [ClaudeAccountID: ClaudeAccountsFeature.StatusEntry] = [
      ClaudeAccount.mainID: .loaded(ClaudeAuthStatus(loggedIn: true)),
      "edrin": .loaded(ClaudeAuthStatus(loggedIn: false)),
      "work": .failed("a made-up reason"),
    ]
    let weekly = ClaudeUsage.Window(percentUsed: 42, resetsAt: nil)
    let asked = LockIsolated<[ClaudeAccountID]>([])

    let lines = ClaudeUsageSidebarPanel.accountLines(
      accounts: accounts,
      statuses: statuses,
      usages: [
        ClaudeAccount.mainID: .init(usage: .init(fiveHour: nil, sevenDay: weekly), fetchedAt: .distantPast)
      ],
      usageFailures: [:],
      logIn: { id in asked.withValue { $0.append(id) } }
    )

    #expect(lines.map(\.account.name) == ["Main", "edrin", "Work"])
    #expect(lines.map(\.weekly) == [weekly, nil, nil])
    #expect(lines.map(\.status) == accounts.map { statuses[$0.id] })
    #expect(lines.map { $0.logIn != nil } == [false, true, false])
    lines[1].logIn?()
    #expect(asked.value == ["edrin"])
  }

  @Test func aLongNameIsCutOnlyWhenTheRowHasNoRoomLeft() throws {
    let accounts = [
      line(ClaudeAccount.mainID, "Main", .loaded(ClaudeAuthStatus(loggedIn: true)), used: 42),
      line("long", "Research and Development Team", .loaded(ClaudeAuthStatus(loggedIn: false))),
    ]

    #expect(try freeRoomAfterTheLastLine(accounts, width: Self.narrowestSidebar) <= 10)
  }

  @Test(arguments: [CGFloat(220), 300])
  func thePercentageStandsAtTheTrailingEdgeAtEveryWidth(width: CGFloat) throws {
    let loggedIn = ClaudeAccountsFeature.StatusEntry.loaded(ClaudeAuthStatus(loggedIn: true))
    let accounts = [
      line(ClaudeAccount.mainID, "Main", loggedIn, used: 42),
      line("edrin", "edrin", loggedIn, used: 7),
      line("work", "Work", loggedIn, used: 93),
    ]

    #expect(try freeRoomAfterTheLastLine(accounts, width: width) <= 4)
  }
}
