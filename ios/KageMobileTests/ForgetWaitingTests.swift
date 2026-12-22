import ComposableArchitecture
import Foundation
import Security
import Testing
import UIKit

@testable import KageMobileKit

/// What the list shows of a Mac from the confirmation of Forget until the Mac is gone from it.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct ForgetWaitingTests {
  private static let waiting = "Forgetting Studio…"

  private static func forgetting(_ app: HostedNewsPhone) async throws {
    let phone = app.phone.phone
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    try #require(phone.alertTitle == "Forget Studio?")
    await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    try #require(await app.window.becomes { phone.typing.connection?.stage == .opening })
    phone.typing.accept()
    try #require(await app.window.becomes { phone.requests == [.forgetThisDevice] })
  }

  private static func hasWheel(_ line: NSObject, in app: HostedNewsPhone) -> Bool {
    app.window.window.all(UIActivityIndicatorView.self).contains {
      $0.isAnimating && isDrawn($0)
        && line.accessibilityFrame.contains(CGPoint(x: $0.frameInWindow.midX, y: $0.frameInWindow.midY))
    }
  }

  private static func isDrawn(_ view: UIView) -> Bool {
    !view.isHidden && view.alpha > 0 && view.superview.map(isDrawn) ?? true
  }

  private static func isForgetOffered(_ app: HostedNewsPhone, for name: String = "Studio") async throws -> Bool {
    let item = await app.reader.menuItem("Forget This Mac", inMenuOf: "Options for \(name)")
    return try !#require(item, "\(app.reader.labels)").attributes.contains(.disabled)
  }

  @Test(.timeLimit(.minutes(2)))
  func theMacSaysThatItIsBeingForgottenUntilItIsGone() async throws {
    let app = try await HostedNewsPhone(.nothing)
    #expect(await app.reader.finds("Options for Studio") != nil)
    try await Self.forgetting(app)
    let line = try #require(await app.reader.finds(Self.waiting), "\(app.reader.labels)")
    #expect(await app.window.becomes { Self.hasWheel(line, in: app) }, "no loading wheel in the waiting line")

    app.phone.typing.answerRun(.success(.carriedOut))
    #expect(await app.window.becomes { app.reader.element("Options for Studio") == nil }, "\(app.reader.labels)")
    #expect(app.reader.element(Self.waiting) == nil)
    #expect(app.reader.element("Options for mini") != nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func theWaitingLineHasTheNameOfTheHeading() async throws {
    let app = try await HostedNewsPhone(.nothing)
    var renamed = app.phone
    renamed.snapshot.machineName = "Workshop"
    await renamed.reports(.nothing)
    try #require(await app.reader.finds("Options for Workshop") != nil, "\(app.reader.labels)")
    try await Self.forgetting(app)
    #expect(await app.reader.finds("Forgetting Workshop…") != nil, "\(app.reader.labels)")
  }

  @Test(.timeLimit(.minutes(2)))
  func aLostConnectionDoesNotTakeThePlaceOfTheWaitingLine() async throws {
    let app = try await HostedNewsPhone(.nothing)
    let phone = app.phone.phone
    try await Self.forgetting(app)
    phone.view(phone.studio).end()
    let mac = phone.studio.id
    try #require(await app.window.becomes { phone.state.projects.macs[id: mac]?.phase != .connected })
    #expect(await app.reader.finds(Self.waiting) != nil, "\(app.reader.labels)")
    #expect(!app.reader.labels.contains { $0.contains("Trying again") || $0 == "Connecting…" }, "\(app.reader.labels)")
    #expect(app.reader.element("Try Again") == nil)
  }

  @Test(.timeLimit(.minutes(2)))
  func theMenuOffersNoSecondForget() async throws {
    let app = try await HostedNewsPhone(.nothing)
    try await Self.forgetting(app)
    #expect(try await !Self.isForgetOffered(app))
  }

  @Test(.timeLimit(.minutes(2)))
  func aMacTheKeychainKeepsShowsItsConnectionAgainAndCanBeForgottenAgain() async throws {
    let app = try await HostedNewsPhone(.nothing)
    let phone = app.phone.phone
    try await Self.forgetting(app)
    #expect(await app.reader.finds(Self.waiting) != nil, "\(app.reader.labels)")
    phone.macsKeychain.fail(with: .keychain(errSecInteractionNotAllowed))
    phone.typing.answerRun(.success(.carriedOut))
    try #require(await app.window.becomes { phone.state.projects.push.forgetting.isEmpty })
    #expect(await app.window.becomes { app.reader.element(Self.waiting) == nil }, "\(app.reader.labels)")
    await phone.waitForAlerts()
    #expect(phone.alertTitle == "Couldn't Forget Studio")
    await phone.dismissAlert()
    await phone.waitForAlerts()

    let view = phone.view(phone.studio)
    view.end()
    for _ in 0..<6 where view.stage != .opening { await phone.waitForConnections(.seconds(5)) }
    view.refuse(KageSSHError.notAccepted)
    #expect(await app.reader.finds("Try Again") != nil, "\(app.reader.labels)")
    #expect(app.reader.element("Forget This Mac") != nil, "\(app.reader.labels)")
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    #expect(phone.alertTitle == "Forget Studio?")
  }

  @Test(.timeLimit(.minutes(2)))
  func tappingForgetTwiceAsksOnce() async throws {
    let phone = try await PushSettingsTests.arrived()
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.send(.projects(.forgetTapped(phone.studio.id)))
    await phone.send(.projects(.alert(.presented(.forgetConfirmed(phone.studio.id)))))
    await phone.waitForAlerts()
    #expect(phone.alert == nil, "asks again: \(String(describing: phone.alertTitle))")
  }
}
