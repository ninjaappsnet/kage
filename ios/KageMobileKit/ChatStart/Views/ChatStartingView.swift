import SwiftUI

/// The chat of a tab whose Claude isn't ready yet.
struct ChatStartingView: View {
  let reason: String?
  let sendsWhenReady: Bool
  let onOpenTerminal: () -> Void

  var body: some View {
    VStack(spacing: 12) {
      ProgressView("Claude is starting…")
      if let reason {
        Text(reason)
          .font(.subheadline)
          .multilineTextAlignment(.center)
        OpenTerminalButton(action: onOpenTerminal)
          .buttonStyle(.bordered)
      }
      if sendsWhenReady {
        Text("Your message goes out as soon as Claude is ready.")
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
      }
    }
    .chatWidth()
  }
}
