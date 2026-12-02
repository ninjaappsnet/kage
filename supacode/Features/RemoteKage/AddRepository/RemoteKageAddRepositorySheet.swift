import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Presents the add sheet for whichever host's heading asked for it.
struct RemoteKageAddRepositorySheetHost: ViewModifier {
  @Environment(\.remoteKageStore) private var store

  func body(content: Content) -> some View {
    if let store {
      content.sheet(
        isPresented: Binding(
          get: { store.addRepositoryDraft != nil },
          set: { isPresented in
            if !isPresented { store.send(.repositoryOperations(.draftChanged(nil))) }
          }
        )
      ) {
        RemoteKageAddRepositorySheet(store: store)
      }
    } else {
      content
    }
  }
}

/// Adds a folder that is on a host, or clones a repository there. Paths are
/// the host's, typed (this Mac can't browse the host's disk).
struct RemoteKageAddRepositorySheet: View {
  let store: StoreOf<RemoteKageFeature>

  private var draft: Binding<RemoteKageAddRepositoryDraft> {
    Binding(
      get: { store.addRepositoryDraft ?? RemoteKageAddRepositoryDraft(hostID: UUID(), mode: .add) },
      set: { store.send(.repositoryOperations(.draftChanged($0))) }
    )
  }

  private var hostName: String {
    store.addRepositoryDraft.flatMap { store.state.host($0.hostID)?.name } ?? "the host"
  }

  var body: some View {
    let mode = draft.wrappedValue.mode
    VStack(alignment: .leading, spacing: 12) {
      Text(mode == .add ? "Add a Folder on \(hostName)" : "Clone a Repository on \(hostName)")
        .appFont(.headline)
      Form {
        switch mode {
        case .add:
          TextField("Path", text: draft.path, prompt: Text("~/Developer/project"))
            .help("The folder on \(hostName), starting with / or ~")
        case .clone:
          TextField("URL", text: draft.url, prompt: Text("https://github.com/owner/repo.git"))
            .help("The repository to clone; \(hostName) uses its own git login")
          TextField("Into", text: draft.parent, prompt: Text("~/Developer"))
            .help("The folder on \(hostName) the clone goes into")
          TextField("Name", text: draft.name, prompt: Text("From the URL"))
            .help("The clone's folder name; leave empty to use the repository's name")
          TextField("Branch", text: draft.branch, prompt: Text("Default branch"))
            .help("The branch to check out; leave empty for the repository's default")
        }
      }
      .monospaced()
      if let problem = draft.wrappedValue.problem {
        Label(problem, systemImage: "exclamationmark.triangle")
          .appFont(.callout)
          .foregroundStyle(.red)
      }
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) {
          store.send(.repositoryOperations(.draftChanged(nil)))
        }
        .keyboardShortcut(.cancelAction)
        .help("Close without adding anything (Esc)")
        Button(mode == .add ? "Add" : "Clone") {
          store.send(.repositoryOperations(.draftSubmitted))
        }
        .keyboardShortcut(.defaultAction)
        .disabled(mode == .add ? draft.wrappedValue.path.isEmpty : draft.wrappedValue.url.isEmpty)
        .help(mode == .add ? "Add this folder to \(hostName)'s sidebar (Return)" : "Clone on \(hostName) (Return)")
      }
    }
    .padding(20)
    .frame(width: 460)
  }
}

/// Requests sent to a host that haven't shown up as a project yet, or failed.
struct RemoteKageRepositoryOperationRows: View {
  let store: StoreOf<RemoteKageFeature>
  let hostID: RemoteKageHost.ID
  let hostName: String

  var body: some View {
    ForEach(store.repositoryOperations.operations(on: hostID).filter { $0.phase != .added }) { operation in
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        if operation.phase.isPending {
          ProgressView()
            .controlSize(.mini)
        } else {
          Image(systemName: "exclamationmark.triangle")
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        Text(operation.statusLine(hostName: hostName))
          .foregroundStyle(.secondary)
          .lineLimit(3)
          .textSelection(.enabled)
        Spacer(minLength: 4)
        Button {
          store.send(.repositoryOperations(.dismiss(operation.id)))
        } label: {
          Image(systemName: "xmark")
            .accessibilityLabel("Dismiss")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(
          operation.phase.isPending
            ? "Stop showing this here; \(hostName) may still finish it" : "Dismiss this message")
      }
      .appFont(.caption)
      .padding(.leading, 8)
      .selectionDisabled()
      .moveDisabled(true)
    }
  }
}
