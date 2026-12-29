import ComposableArchitecture
import SwiftUI

/// The notification switch of one Mac and what it means.
struct PushSettingsView: View {
  @Bindable var store: StoreOf<ProjectsFeature>
  let mac: PairedMac.ID
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let content = PushSettingsContent(store.state, mac: mac)
    NavigationStack {
      Form {
        Section {
          Toggle(isOn: Binding(get: { content.isOn }, set: { store.send(.push(.switchChanged(mac, $0))) })) {
            Label("Notifications", systemImage: "bell.badge")
          }
          .disabled(content.isChanging)
          .help("Turn notifications from \(content.name) on or off")
          if let progress = content.progress {
            HStack(spacing: 8) {
              ProgressView()
              Text(progress)
                .foregroundStyle(.secondary)
            }
          }
        } footer: {
          Text(content.explanation)
        }
        if let note = content.note {
          Section {
            Label(note, systemImage: "exclamationmark.triangle")
              .foregroundStyle(.secondary)
          }
        }
      }
      .navigationTitle(content.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        Button("Done") { dismiss() }
          .help("Close the notification settings")
      }
    }
    .alert($store.scope(state: \.alertOverNews, action: \.alert))
  }
}

extension View {
  /// The notification settings of the Mac they were opened for.
  func pushSettings(_ store: StoreOf<ProjectsFeature>) -> some View {
    sheet(
      isPresented: Binding(
        get: { store.push.settings != nil }, set: { if !$0 { store.send(.push(.settingsShown(nil))) } })
    ) {
      if let mac = store.push.settings { PushSettingsView(store: store, mac: mac).gone(onceLocked: !store.isAllowed) }
    }
  }
}
