import SwiftUI

extension View {
  /// Takes what a sheet shows away in the step in which the lock closes. The sheet itself goes with an animation, and
  /// what it still showed could be read until that is over.
  func gone(onceLocked isLocked: @autoclosure @escaping () -> Bool) -> some View {
    modifier(GoneOnceLocked(isLocked: isLocked))
  }
}

/// Asks in its own body, because the view that presents the sheet goes in the same step and updates it no more.
private struct GoneOnceLocked: ViewModifier {
  let isLocked: () -> Bool

  func body(content: Content) -> some View {
    if !isLocked() { content }
  }
}
