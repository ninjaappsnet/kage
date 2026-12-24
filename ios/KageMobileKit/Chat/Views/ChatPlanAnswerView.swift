import SwiftUI

struct ChatPlanWords: View {
  var body: some View {
    Text(ChatPlanLine.words)
      .font(.subheadline)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// Under the step of a plan that waits: where it is answered, and the way there.
struct ChatPlanAnswer: View {
  let onOpenTerminal: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ChatPlanWords()
      OpenTerminalButton(action: onOpenTerminal)
        .buttonStyle(.borderedProminent)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.bottom, 12)
  }
}
