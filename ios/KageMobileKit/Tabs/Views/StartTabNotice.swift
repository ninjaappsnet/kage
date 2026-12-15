import SwiftUI

/// Takes the place of the notice that a tab has no running session.
struct StartTabNotice: View {
  let content: TabStartContent
  let onStart: () -> Void

  var body: some View {
    VStack(spacing: 12) {
      switch content.phase {
      case .offered:
        Text("This tab has no running session on the Mac.")
          .font(.callout)
          .foregroundStyle(.secondary)
        Button("Start Tab", systemImage: "play.fill", action: onStart)
          .buttonStyle(.borderedProminent)
          .help("Start this tab's session on \(content.macName)")
      case .starting:
        HStack(spacing: 8) {
          ProgressView()
          Text("Starting on \(content.macName)…")
            .font(.callout)
            .foregroundStyle(.secondary)
        }
      case .failed(let reason):
        Label("Couldn't Start This Tab", systemImage: "exclamationmark.triangle")
          .font(.headline)
        Text(reason)
          .font(.callout)
          .foregroundStyle(.secondary)
        Button("Retry", systemImage: "arrow.clockwise", action: onStart)
          .buttonStyle(.bordered)
          .help("Ask \(content.macName) to start this tab's session again")
      }
    }
    .multilineTextAlignment(.center)
    .padding()
  }
}
