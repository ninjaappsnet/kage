import XCTest

/// iPadOS turns no window for the app in it, only when the device is turned. For the tests that run after this one.
final class DeviceTurnUITests: XCTestCase {
  @MainActor
  func testTurnsTheDevice() throws {
    let side = ProcessInfo.processInfo.environment["KAGE_TURN_DEVICE"]
    try XCTSkipIf(side == nil, "KAGE_TURN_DEVICE isn't set")
    XCUIApplication().launch()
    XCUIDevice.shared.orientation = side == "landscape" ? .landscapeLeft : .portrait
    sleep(3)
  }
}
