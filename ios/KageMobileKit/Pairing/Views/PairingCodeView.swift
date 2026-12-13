import SwiftUI

struct PairingCodeView: View {
  let content: PairingCodeContent
  let onCancel: () -> Void

  var body: some View {
    VStack(spacing: 24) {
      Text(content.prompt)
        .font(.title3)
      Text(content.digits)
        .font(.largeTitle.monospacedDigit().bold())
        .monospaced()
        .textSelection(.enabled)
        .accessibilityLabel(content.spokenDigits)
      ProgressView(content.waiting)
      Button("Cancel", role: .cancel, action: onCancel)
        .help("Stop pairing and scan another code")
    }
    .padding()
  }
}
