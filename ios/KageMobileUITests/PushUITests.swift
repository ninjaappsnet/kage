import XCTest

/// Turns notifications on for the Mac the drive script in the contract folder pairs (drive-push.sh), lets iOS show one,
/// opens its tab the way a tap does, and shows what a tap on a gone tab or Mac says. Skipped unless that script names
/// the tab the notification is for.
@MainActor
final class PushUITests: XCTestCase {
  let app = XCUIApplication()
  let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  private let environment = ProcessInfo.processInfo.environment

  override func setUp() async throws {
    try XCTSkipIf(environment["KAGE_PUSH_TAB"] == nil, "only drive-push.sh runs this")
    continueAfterFailure = false
  }

  /// Turning on asks Apple for a token.
  func testTurningOnAsksIOSAndIOSShowsANotification() throws {
    let tab = try XCTUnwrap(environment["KAGE_PUSH_TAB"])
    let title = try XCTUnwrap(environment["KAGE_PUSH_TAB_TITLE"])
    launch("settings")
    let toggle = app.switches.firstMatch
    XCTAssertTrue(toggle.waitForExistence(timeout: 90), "the notification settings never came")
    XCTAssertTrue(waitUntil(timeout: 60) { toggle.isHittable }, "the settings stayed behind the app's Face ID")
    XCTAssertEqual(toggle.value as? String, "0")
    picture("1-settings-off")

    launch("on")
    let allow = springboard.alerts.buttons["Allow"]
    XCTAssertTrue(allow.waitForExistence(timeout: 90), "iOS never asked for permission")
    picture("2-permission")
    allow.tap()
    let settled = waitUntil(timeout: 180) { self.app.switches.firstMatch.value as? String == "1" || self.hasNote }
    sleep(2)
    picture("3-settings-after-allow")
    XCTAssertTrue(settled, "the switch neither turned on nor said why")

    launch("notify|\(tab)|question")
    XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 90), "the projects never came")
    XCUIDevice.shared.press(.home)
    let banner = springboard.otherElements["Notification"].firstMatch
    XCTAssertTrue(banner.waitForExistence(timeout: 30), "iOS showed no notification")
    picture("4-notification")
  }

  func testANotificationOpensItsChatAndAGoneTabOrMacSaysSo() throws {
    let tab = try XCTUnwrap(environment["KAGE_PUSH_TAB"])
    launch("open|\(tab)")
    let opened = waitUntil(timeout: 90) { self.isChat }
    sleep(3)
    picture("5-opened-as-chat")
    XCTAssertTrue(opened, "the tap didn't open the chat")

    launch("open|\(UUID().uuidString)")
    XCTAssertTrue(alertShows, "no word of the gone tab")
    picture("6-tab-gone")

    launch("gone-mac")
    XCTAssertTrue(alertShows, "no word of the gone Mac")
    picture("7-mac-gone")
  }

  private var alertShows: Bool {
    let alert = app.alerts["Can't Open This Notification"]
    return alert.waitForExistence(timeout: 90) && waitUntil(timeout: 60) { alert.isHittable }
  }

  private var hasNote: Bool { app.images["exclamationmark.triangle"].exists }

  private var isChat: Bool { app.buttons["Show Terminal"].exists }

  private func launch(_ debug: String) {
    app.terminate()
    app.launchEnvironment["KageDebugPush"] = debug
    app.launch()
  }

  private func waitUntil(timeout: TimeInterval, _ condition: @escaping () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
      if condition() { return true }
      RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }
    return condition()
  }

  private func picture(_ name: String) {
    guard let folder = environment["KAGE_UI_SHOTS"] else { return }
    let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    let url = URL(fileURLWithPath: folder).appendingPathComponent("\(device)-push-\(name).png")
    try? XCUIScreen.main.screenshot().pngRepresentation.write(to: url)
  }
}
