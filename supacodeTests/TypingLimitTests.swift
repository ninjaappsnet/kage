import Foundation
import Testing

@testable import supacode

struct TypingLimitTests {
  /// The marks of a paste are 6 bytes each and a Return at most 8.
  private static let aroundAText = 20

  @Test func twoOfTheLongestTextsFitIntoWhatZmxHolds() throws {
    let together = 2 * (DeviceTypingLimit.longestText + Self.aroundAText)
    #expect(try together < InputZmxHolds.size())
  }

  @Test func theLimitIsTheOneTheAppNames() {
    #expect(DeviceTypingLimit.longestText == 100_000)
  }

  @Test func aSourceThatNoLongerSaysItIsNoticed() throws {
    #expect(try InputZmxHolds.size(in: "  const PTY_WRITE_BUF_MAX = 3 * 1024;") == 3_072)
    #expect(throws: InputZmxHolds.Unsaid.self) { try InputZmxHolds.size(in: "const PTY_WRITE_BUF_MAX = max_size;") }
  }
}
