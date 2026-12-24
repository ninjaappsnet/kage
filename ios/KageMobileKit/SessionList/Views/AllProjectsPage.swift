import SwiftUI

struct AllProjectsPage: View {
  let content: SessionListContent
  let onOpen: (ProjectPlace) -> Void

  var body: some View {
    List {
      ForEach(content.macsWithProjects) { mac in
        Section {
          if let status = mac.status { ConnectionStatusLine(status: status) }
          if mac.hasNoProjects { Text(MacSessions.noProjects).foregroundStyle(.secondary) }
          ForEach(mac.projects) { project in
            Button {
              onOpen(project.place)
            } label: {
              PageLink(title: project.name, note: project.sessionCount)
            }
            .foregroundStyle(.primary)
            .help("Show the worktrees of \(project.name)")
          }
        } header: {
          Text(mac.name)
            .foregroundStyle(Color.primary)
        }
      }
    }
    .listPage()
    .navigationTitle("All Projects")
    .navigationSubtitle(content.workspace ?? "")
    .navigationBarTitleDisplayMode(.inline)
  }
}

extension View {
  /// A page keeps the look of the list it opened from, which the iPad's sidebar gives only to its first screen.
  @ViewBuilder func listPage() -> some View {
    if UIDevice.current.userInterfaceIdiom == .pad {
      listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .secondarySystemBackground))
    } else {
      self
    }
  }
}
