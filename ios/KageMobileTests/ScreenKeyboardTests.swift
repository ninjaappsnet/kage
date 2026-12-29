import Testing

@MainActor
@Suite(.serialized)
struct ScreenKeyboardTests {
  @Test(arguments: [true, false])
  func oneLetGoLateLeavesTheSettingToTheOneInUse(_ staysAway: Bool) throws {
    var keyboards = [try ScreenKeyboard(staysAway: !staysAway), try ScreenKeyboard(staysAway: staysAway)]
    keyboards.removeFirst()
    #expect(ScreenKeyboard.isKeptAway == staysAway)
    keyboards.removeAll()
    #expect(ScreenKeyboard.isKeptAway == false, "it stays set for the next test")
  }
}
