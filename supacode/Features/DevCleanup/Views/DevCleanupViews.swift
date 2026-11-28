import ComposableArchitecture
import Sharing
import SwiftUI

/// The review sheet: what can be deleted on each machine, grouped by kind.
struct DevCleanupReviewView: View {
  let store: StoreOf<DevCleanupReviewFeature>

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Clean Up After Merge")
        .font(.title2)
        .bold()
      Text(
        "These can all be rebuilt or downloaded again. What you tick is deleted permanently, not moved to the Trash."
      )
      .font(.callout)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
      content
      footer
    }
    .padding(20)
    .frame(width: 680, height: 540)
  }

  @ViewBuilder
  private var content: some View {
    switch store.phase {
    case .reviewing, .deleting:
      List {
        ForEach(store.machines) { machine in
          Section {
            if let error = machine.error {
              Label(error, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
            }
            ForEach(DevCleanupCategory.allCases, id: \.self) { category in
              let candidates = machine.candidates.filter { $0.category == category }
              if !candidates.isEmpty {
                groupRow(machine: machine, category: category, candidates: candidates)
                ForEach(candidates, id: \.path) { candidate in
                  itemRow(machine: machine, candidate: candidate)
                }
              }
            }
          } header: {
            Text(machine.target.name)
          }
        }
      }
      .disabled(store.phase == .deleting)
    case .finished(let freed, let problems):
      VStack(alignment: .leading, spacing: 8) {
        Label("Freed \(Self.size(freed)).", systemImage: "checkmark.circle")
          .font(.headline)
        if !problems.isEmpty {
          ScrollView {
            VStack(alignment: .leading, spacing: 4) {
              ForEach(problems, id: \.self) { problem in
                Text(problem)
                  .font(.callout)
                  .foregroundStyle(.secondary)
                  .textSelection(.enabled)
              }
            }
          }
        }
        Spacer(minLength: 0)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private func groupRow(
    machine: DevCleanupMachineScan,
    category: DevCleanupCategory,
    candidates: [DevCleanupScript.Candidate]
  ) -> some View {
    let ids = candidates.map { DevCleanupItemID(machine: machine.id, path: $0.path) }
    let isOn = Binding(
      get: { ids.allSatisfy(store.selected.contains) },
      set: { _ in store.send(.toggleGroup(machine: machine.id, category: category)) }
    )
    return HStack(alignment: .firstTextBaseline) {
      Toggle(isOn: isOn) {
        VStack(alignment: .leading, spacing: 2) {
          Text(category.title)
            .font(.headline)
          Text(category.explanation)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
      }
      .toggleStyle(.checkbox)
      .help("Tick or untick everything in this group")
      Spacer()
      Text(Self.size(candidates.reduce(0) { $0 + $1.kilobytes }))
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
  }

  private func itemRow(machine: DevCleanupMachineScan, candidate: DevCleanupScript.Candidate) -> some View {
    let id = DevCleanupItemID(machine: machine.id, path: candidate.path)
    let isOn = Binding(
      get: { store.selected.contains(id) },
      set: { _ in store.send(.toggleItem(id)) }
    )
    return HStack(alignment: .firstTextBaseline) {
      Toggle(isOn: isOn) {
        VStack(alignment: .leading, spacing: 1) {
          Text(candidate.path)
            .font(.callout.monospaced())
            .lineLimit(1)
            .truncationMode(.middle)
          if !candidate.detail.isEmpty {
            Text(candidate.detail)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
      }
      .toggleStyle(.checkbox)
      .help(candidate.path)
      Spacer()
      Text(Self.size(candidate.kilobytes))
        .font(.callout)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
    .padding(.leading, 20)
  }

  private var footer: some View {
    HStack {
      switch store.phase {
      case .reviewing:
        Text("Selected: \(Self.size(store.selectedKilobytes))")
          .monospacedDigit()
          .foregroundStyle(.secondary)
        Spacer()
        Button("Not Now") { store.send(.cancelTapped) }
          .keyboardShortcut(.cancelAction)
          .help("Close without deleting anything (Esc)")
        Button("Delete Selected", role: .destructive) { store.send(.deleteTapped) }
          .disabled(store.selected.isEmpty)
          .help("Permanently delete the ticked items")
      case .deleting:
        ProgressView()
          .controlSize(.small)
        Text("Deleting…")
          .foregroundStyle(.secondary)
        Spacer()
      case .finished:
        Spacer()
        Button("Done") { store.send(.doneTapped) }
          .keyboardShortcut(.defaultAction)
          .help("Close (Return)")
      }
    }
  }

  static func size(_ kilobytes: Int64) -> String {
    (kilobytes * 1024).formatted(.byteCount(style: .file))
  }
}

/// Settings → Disk Cleanup.
struct DevCleanupSettingsView: View {
  let store: StoreOf<DevCleanupFeature>
  @Shared(.appStorage("devCleanupAfterMergeEnabled")) private var isEnabled = true

  var body: some View {
    Form {
      Section {
        Toggle(
          "Offer to clean up after a merge",
          isOn: Binding(get: { isEnabled }, set: { value in $isEnabled.withLock { $0 = value } })
        )
        .help("After a pull request merges or a branch lands in the default branch, look for things to delete")
        Text(
          """
          After a pull request merges, or a worktree's branch is merged into the default branch, Kage looks for \
          things that can be rebuilt: git-ignored build output in merged worktrees, Xcode build data for merged or \
          deleted projects, and large tool caches. It looks on this Mac and on the remote hosts that are online, \
          skipping network drives, and shows what it found before anything is deleted.
          """
        )
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      }
      Section {
        HStack(spacing: 8) {
          Button("Scan Now") { store.send(.scanNowTapped) }
            .disabled(store.isScanning)
            .help("Look for things to clean up now, on this Mac and the online remote hosts")
          if store.isScanning {
            ProgressView()
              .controlSize(.small)
            Text("Scanning…")
              .foregroundStyle(.secondary)
          } else if let message = store.lastMessage {
            Text(message)
              .foregroundStyle(.secondary)
              .textSelection(.enabled)
          }
        }
      }
    }
    .formStyle(.grouped)
  }
}
