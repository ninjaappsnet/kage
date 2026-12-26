import SwiftUI

/// The first step of a new conversation: the project it starts in.
struct ChooseProjectPage: View {
  let content: SessionListContent
  let onChoose: (ProjectPlace) -> Void

  var body: some View {
    List {
      ForEach(content.macsWithProjects) { mac in
        Section {
          if let obstacle = mac.obstacle {
            ConnectionStatusLine(status: obstacle)
          } else {
            if let status = mac.status { ConnectionStatusLine(status: status) }
            if mac.hasNoProjects { Text(MacSessions.noProjects).foregroundStyle(.secondary) }
            ForEach(mac.startable) { project in
              Button {
                onChoose(project.place)
              } label: {
                PageLink(title: project.name, note: project.worktrees)
              }
              .foregroundStyle(.primary)
              .help("Start a conversation in \(project.name)")
            }
          }
        } header: {
          Text(mac.name)
            .foregroundStyle(Color.primary)
        }
      }
    }
    .listPage()
    .navigationTitle("New Conversation")
    .navigationSubtitle(content.workspace.map { "Choose a project in \($0)" } ?? "Choose a project")
    .navigationBarTitleDisplayMode(.inline)
  }
}

struct NewConversationButton: View {
  let onTap: () -> Void

  var body: some View {
    Button("New Conversation", systemImage: "plus", action: onTap)
      .help("Choose a project for a new conversation")
  }
}
