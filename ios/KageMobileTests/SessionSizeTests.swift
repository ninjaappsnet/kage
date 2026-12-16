import ComposableArchitecture
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

@MainActor
@Suite(.serialized)
struct SessionSizeTests {
  enum Device: String, CaseIterable {
    case iPhone
    case iPad

    var size: CGSize {
      switch self {
      case .iPhone: CGSize(width: 402, height: 874)
      case .iPad: CGSize(width: 1032, height: 1376)
      }
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: Device.allCases, [[200, 60], [40, 12]])
  func watchingNeverChangesTheSessionsSizeAndFollowsWhenSomebodyElseDoes(device: Device, size: [Int]) async throws {
    let session = try await LiveSession(columns: size[0], rows: size[1], writing: [Data("sized\r\n".utf8)])
    defer { session.removeTab() }
    let phone = try LivePhone(try await .paired())
    phone.open(session.tab)
    let shown = try ShownTerminal(phone.screen, size: device.size)
    #expect(try await phone.shows(await session.lines()))
    #expect(await shown.becomes { shown.label == "sized" })

    shown.scrollView.zoom(by: 3, at: CGPoint(x: 50, y: 50))
    shown.drawNow()
    shown.window.frame.size = CGSize(width: device.size.height, height: device.size.width)
    shown.window.layoutIfNeeded()
    shown.drawNow()
    #expect(try await phone.shows(await session.write(Data("more\r\n".utf8))))
    let watched = try await session.report()
    #expect(watched.size == size)
    #expect(watched.sizes == [], "the session's terminal was resized")

    let other = [size[0] + 17, size[1] + 5]
    #expect(try await session.report(resize: other).size == other)
    #expect(
      await phone.becomes {
        let picture = phone.screen.picture()
        return picture.columns == other[0] && picture.sessionRows == other[1]
      }, "the app didn't follow the session's new size")
    try await session.write(Data("after".utf8))
    #expect(await phone.becomes { phone.lines.contains("after") })
    await phone.leave()
    let left = try await session.end()
    #expect(left.size == other)
    #expect(left.sizes == [other], "only the Mac may resize the session")
    #expect(left.input.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func aSizeSetJustBeforeTheMacsWindowClosesStaysWhileThePhoneWatches() async throws {
    let session = try await LiveSession(columns: 100, rows: 30, writing: [Data("before\r\n".utf8)])
    defer { session.removeTab() }
    let phone = try LivePhone(try await .paired())
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    #expect(try await session.report(resize: [140, 50], detach: true).size == [140, 50])
    #expect(await phone.becomes { phone.session?.isLive == true && phone.screen.picture().columns == 140 })
    try await session.write(Data("after\r\n".utf8))
    #expect(await phone.becomes { phone.lines.contains("after") })
    #expect(phone.screen.picture().columns == 140)
    #expect(phone.screen.picture().sessionRows == 50)
    await phone.leave()
    let left = try await session.end()
    #expect(left.size == [140, 50])
    #expect(left.sizes == [[140, 50]], "only the Mac may resize the session")
    #expect(left.input.isEmpty)
  }

  @Test(.timeLimit(.minutes(2)))
  func watchingASessionWithoutAWindowOnTheMacLeavesItsSize() async throws {
    let session = try await LiveSession(columns: 132, rows: 43, writing: [Data("alone\r\n".utf8)])
    defer { session.removeTab() }
    _ = try await session.report(detach: true)
    let phone = try LivePhone(try await .paired())
    phone.open(session.tab)
    #expect(try await phone.shows(await session.lines()))
    #expect(try await phone.shows(await session.write(Data("still alone\r\n".utf8))))
    #expect(phone.screen.picture().columns == 132)
    await phone.leave()
    let left = try await session.end()
    #expect(left.size == [132, 43])
    #expect(left.sizes == [], "the session's terminal was resized")
    #expect(left.input.isEmpty)
  }
}
