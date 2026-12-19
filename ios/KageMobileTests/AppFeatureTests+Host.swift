import ComposableArchitecture
import SwiftUI
import Testing

@testable import KageMobile
@testable import KageMobileKit

extension AppFeatureTests {
  @Test(.timeLimit(.minutes(1)))
  func theAppTheTestsRunInDoesNothingByItself() async throws {
    let shown = try ShownWindow(Color.clear)
    _ = await shown.becomes(within: 3) { KageMobileApp.store.withState(\.lock) != AppLockFeature.State() }
    #expect(KageMobileApp.store.withState(\.lock) == AppLockFeature.State())
  }
}
