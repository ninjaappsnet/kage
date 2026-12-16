import ComposableArchitecture
import SwiftUI

struct PullRequestView: View {
  @Bindable var store: StoreOf<ProjectsFeature>
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      ZStack {
        if let content = PullRequestContent(store.state) {
          switch content.shown {
          case .pullRequest(let details):
            PullRequestDetails(
              details: details, status: content.status, notice: notice(of: content)
            ) { action in
              let ask = PullRequestsAction.Ask(
                place: content.place, number: details.number, sigil: details.sigil, action: action)
              store.send(.pullRequests(.tapped(ask)))
            }
          case .none(let reason):
            ContentUnavailableView {
              Label("No Pull Request", systemImage: "arrow.triangle.pull")
            } description: {
              Text(reason)
            } actions: {
              notice(of: content)
            }
          case .olderMac(let reason):
            ContentUnavailableView(
              "Update \(content.mac)", systemImage: "arrow.down.circle", description: Text(reason))
          }
        }
      }
      .navigationTitle("Pull Request")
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

  private func notice(of content: PullRequestContent) -> PullRequestNotice? {
    content.notice.map { notice in
      PullRequestNotice(notice: notice) { store.send(.pullRequests(.noticeDismissed(content.place))) }
    }
  }
}

private struct PullRequestDetails: View {
  let details: PullRequestContent.Details
  let status: ConnectionStatus?
  let notice: PullRequestNotice?
  let onAction: (DevicePullRequestAction) -> Void

  var body: some View {
    List {
      if let status {
        Text(status.text)
          .font(.callout)
          .foregroundStyle(.secondary)
      }
      Section {
        VStack(alignment: .leading, spacing: 4) {
          Text("\(details.heading) · \(details.state)")
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Text(details.title)
            .font(.headline)
          Text(details.branches)
            .font(.caption.monospaced())
            .foregroundStyle(.secondary)
        }
        if let author = details.author { LabeledContent("Author", value: author) }
        if let readiness = details.mergeReadiness { LabeledContent("Merging", value: readiness) }
      }
      if notice != nil || !details.actions.isEmpty {
        Section("Actions") {
          notice
          ForEach(details.actions, id: \.self) { action in
            Button(
              action.title(details.forge), systemImage: action.symbol, role: action == .close ? .destructive : nil
            ) {
              onAction(action)
            }
            .disabled(notice?.notice.isWorking == true)
            .help("\(action.title(details.forge)) on the Mac")
          }
        }
      }
      if let summary = details.checkSummary {
        Section("Checks") {
          Text(summary)
            .foregroundStyle(.secondary)
          ForEach(details.checks) { PullRequestCheckRow(check: $0) }
        }
      }
    }
  }
}

private struct PullRequestNotice: View {
  let notice: PullRequestContent.Notice
  let onDismiss: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      if notice.isWorking { ProgressView() }
      if notice.isProblem {
        Image(systemName: "exclamationmark.triangle")
          .foregroundStyle(.red)
          .accessibilityHidden(true)
      }
      Text(notice.text)
        .font(.callout)
        .foregroundStyle(notice.isProblem ? .primary : .secondary)
      if !notice.isWorking {
        Spacer()
        Button("Dismiss", systemImage: "xmark", action: onDismiss)
          .labelStyle(.iconOnly)
          .buttonStyle(.borderless)
          .help("Dismiss this message")
      }
    }
  }
}

private struct PullRequestCheckRow: View {
  let check: PullRequestContent.Check

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        Text(check.name)
        Text(check.state.label)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    } icon: {
      Image(systemName: check.state.symbol)
        .foregroundStyle(check.state.color)
        .accessibilityHidden(true)
    }
    .accessibilityElement(children: .combine)
  }
}

extension ForgePullRequestCheckState {
  fileprivate var symbol: String {
    switch self {
    case .success: "checkmark.circle.fill"
    case .failure: "xmark.circle.fill"
    case .inProgress, .expected: "clock"
    case .skipped: "slash.circle"
    }
  }

  fileprivate var color: Color {
    switch self {
    case .success: .green
    case .failure: .red
    case .inProgress, .expected: .orange
    case .skipped: .secondary
    }
  }
}
