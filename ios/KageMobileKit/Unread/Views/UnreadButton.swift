import ComposableArchitecture
import SwiftUI

/// Opens the unread list, in the bar of the sessions while something is unread.
struct UnreadButton: View {
  let store: StoreOf<ProjectsFeature>

  var body: some View {
    let content = UnreadContent(store.state)
    if content.count > 0 {
      Button(content.summary, systemImage: "bell.badge") { store.send(.unread(.shownChanged(true))) }
        .help("Show the unread notifications")
    }
  }
}

/// Stands above the sessions while a Mac didn't take a read.
struct UnreadProblemRow: View {
  let store: StoreOf<ProjectsFeature>

  var body: some View {
    if UnreadContent(store.state).hasProblem {
      Section {
        Button("Not everything could be marked read.", systemImage: "exclamationmark.triangle") {
          store.send(.unread(.shownChanged(true)))
        }
        .font(.callout)
        .help("Show the unread notifications")
      }
    }
  }
}
