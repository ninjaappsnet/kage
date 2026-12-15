import ComposableArchitecture
import SwiftUI

struct UnreadView: View {
  @Bindable var store: StoreOf<ProjectsFeature>
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let content = UnreadContent(store.state)
    NavigationStack {
      List {
        ForEach(content.macs) { mac in
          Section(mac.name) {
            if let status = mac.status {
              Text(status.text)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            ForEach(mac.items) { item in
              UnreadRow(
                item: item, onOpen: { store.send(.unread(.opened(item.place, tab: item.tab))) },
                onMarkRead: { store.send(.unread(.markReadTapped(item.place, $0))) })
            }
            ForEach(mac.notes) { note in
              UnreadNoteRow(note: note) { store.send(.unread(.markReadTapped(note.id, nil))) }
            }
          }
        }
        ForEach(content.olderMacs, id: \.self) { mac in
          Section(mac) { OlderMacNotice() }
        }
      }
      .overlay {
        if content.macs.isEmpty, content.olderMacs.isEmpty {
          ContentUnavailableView(
            "No Unread Notifications", systemImage: "bell.slash",
            description: Text("Unread agent and terminal notifications from your Macs appear here."))
        }
      }
      .navigationTitle("Unread")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        Button("Done") { dismiss() }
          .help("Go back to the projects")
      }
    }
    .presentationSizing(.page)
    .presentationBackground(.background)
    .alert($store.scope(state: \.alertOverNews, action: \.alert))
  }
}

struct OlderMacNotice: View {
  static let text = "Update Kage on this Mac to see its unread notifications and pull requests here."

  var body: some View {
    Text(Self.text)
      .font(.callout)
      .foregroundStyle(.secondary)
  }
}

private struct UnreadRow: View {
  let item: UnreadContent.Item
  let onOpen: () -> Void
  let onMarkRead: (MacSnapshot.Notification.ID?) -> Void

  var body: some View {
    HStack(alignment: .top) {
      Button(action: onOpen) {
        VStack(alignment: .leading, spacing: 4) {
          heading
          if !item.body.isEmpty {
            Text(UnreadContent.styled(item.body))
              .font(.callout)
          }
          Text(item.source)
            .font(.caption)
            .foregroundStyle(.secondary)
          if let problem = item.problem { UnreadProblem(text: problem) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
      }
      .foregroundStyle(.primary)
      .accessibilityElement(children: .combine)
      .help(item.tab == nil ? "Show its worktree" : "Show its tab")
      Menu("Options for \(item.title)", systemImage: "ellipsis.circle") {
        Button("Mark as Read", systemImage: "checkmark.circle") { onMarkRead(item.id) }
        Button("Mark All in \(item.worktree) as Read", systemImage: "checkmark.circle.badge.plus") { onMarkRead(nil) }
      }
      .labelStyle(.iconOnly)
      .help("Mark this or everything in \(item.worktree) as read")
    }
    .buttonStyle(.borderless)
    .swipeActions {
      Button("Mark as Read", systemImage: "checkmark.circle") { onMarkRead(item.id) }
        .help("Mark this as read on the Mac")
    }
  }

  private var heading: some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .firstTextBaseline) {
        title
        Spacer()
        age
      }
      VStack(alignment: .leading) {
        title
        age
      }
    }
  }

  private var title: some View {
    Text(item.title)
      .font(.headline)
  }

  private var age: some View {
    Text(item.createdAt, style: .relative)
      .font(.caption)
      .foregroundStyle(.secondary)
  }
}

private struct UnreadNoteRow: View {
  let note: UnreadContent.Note
  let onMarkRead: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(note.text)
        .foregroundStyle(.secondary)
      if let problem = note.problem { UnreadProblem(text: problem) }
      Button("Mark All as Read", systemImage: "checkmark.circle", action: onMarkRead)
        .buttonStyle(.bordered)
        .accessibilityLabel("Mark All in \(note.worktree) as Read")
        .help("Mark everything in \(note.worktree) as read on the Mac")
    }
  }
}

private struct UnreadProblem: View {
  let text: String

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "exclamationmark.triangle")
        .foregroundStyle(.red)
        .accessibilityHidden(true)
      Text(text)
    }
    .font(.callout)
  }
}

extension UnreadContent.Item {
  var source: String { [worktree, tabTitle].compactMap(\.self).joined(separator: " · ") }
}

extension UnreadContent.Note {
  var text: String { unlisted == 0 ? worktree : "\(unlisted) more unread in \(worktree)" }
}
