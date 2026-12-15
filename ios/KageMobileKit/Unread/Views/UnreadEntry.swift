import ComposableArchitecture
import SwiftUI

/// Opens the unread list, at the top of the projects while something is unread.
struct UnreadEntry: View {
  let store: StoreOf<ProjectsFeature>

  var body: some View {
    let content = UnreadContent(store.state)
    if content.count > 0 {
      Section {
        Button {
          store.send(.unread(.shownChanged(true)))
        } label: {
          HStack {
            Label {
              VStack(alignment: .leading, spacing: 2) {
                Text("Unread")
                if content.hasProblem {
                  Text("Not everything could be marked read.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
              }
            } icon: {
              Image(systemName: "bell.badge")
            }
            Spacer()
            Text(content.count.formatted())
              .monospacedDigit()
              .foregroundStyle(.secondary)
          }
          .contentShape(.rect)
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(content.summary)
        .help("Show the unread notifications")
      }
    }
  }
}
