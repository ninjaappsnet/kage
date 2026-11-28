import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Under a remote host's band: "Kage 1.4.1 · Update to 1.8.0" when the host
/// runs an older Kage than this Mac, then the update's progress and outcome.
struct RemoteKageUpdateRow: View {
  @Bindable var store: StoreOf<RemoteKageFeature>
  let hostID: RemoteKageHost.ID

  enum Display: Equatable {
    case offer(from: String?, target: String)
    case updating(target: String)
    case updated(target: String)
    case failed(String, retry: String?)

    static func make(
      hostVersion: String?,
      status: RemoteKageFeature.HostStatus?,
      localVersion: String,
      inProgress: String?,
      outcome: RemoteKageUpdateFeature.Outcome?
    ) -> Display? {
      if let inProgress { return .updating(target: inProgress) }
      let offer = RemoteKageUpdate.offer(hostVersion: hostVersion, hostStatus: status, localVersion: localVersion)
      switch outcome {
      case .updated(let version) where hostVersion != version:
        return .updated(target: version)
      case .failed(let message):
        return .failed(message, retry: offer)
      default:
        return offer.map { .offer(from: hostVersion, target: $0) }
      }
    }
  }

  static var localVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
  }

  var body: some View {
    let hostState = store.hostStates[hostID]
    if let host = store.hosts.first(where: { $0.id == hostID }),
      let display = Display.make(
        hostVersion: hostState?.lastSnapshot?.kageVersion,
        status: hostState?.status,
        localVersion: Self.localVersion,
        inProgress: store.update.inProgress[hostID],
        outcome: store.update.outcomes[hostID]
      )
    {
      content(display, host: host, hostVersion: hostState?.lastSnapshot?.kageVersion)
        .appFont(.caption)
        .padding(.leading, 8)
        .selectionDisabled()
        .moveDisabled(true)
        .alert(confirmation)
    }
  }

  /// The shared alert, presented only by the row that asked for it. The
  /// window-modal sheet keeps that row on screen while it shows.
  private typealias AlertStore = Store<AlertState<RemoteKageUpdateFeature.Alert>, RemoteKageUpdateFeature.Alert>

  private var confirmation: Binding<AlertStore?> {
    let alert = $store.scope(state: \.update.alert, action: \.update.alert)
    return Binding(
      get: { store.update.confirmingHostID == hostID ? alert.wrappedValue : nil },
      set: { alert.wrappedValue = $0 }
    )
  }

  @ViewBuilder
  private func content(_ display: Display, host: RemoteKageHost, hostVersion: String?) -> some View {
    switch display {
    case .offer(let from, let version):
      HStack(spacing: 6) {
        Text(from.map { "Kage \($0)" } ?? "Older Kage")
          .foregroundStyle(.secondary)
        Button("Update to \(version)") {
          store.send(.update(.updateTapped(host, from: from, target: version)))
        }
        .buttonStyle(.link)
        .help("Update Kage on \(host.name) to \(version), the version this Mac runs")
      }
    case .updating(let version):
      HStack(spacing: 6) {
        ProgressView()
          .controlSize(.mini)
        Text("Updating Kage to \(version)…")
          .foregroundStyle(.secondary)
      }
    case .updated(let version):
      Label("Updated to \(version), starting…", systemImage: "checkmark.circle")
        .foregroundStyle(.secondary)
    case .failed(let message, let retry):
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Label("Update failed: \(message)", systemImage: "exclamationmark.triangle")
          .foregroundStyle(.secondary)
          .lineLimit(3)
          .textSelection(.enabled)
        if let retry {
          Button("Retry") {
            store.send(.update(.updateTapped(host, from: hostVersion, target: retry)))
          }
          .buttonStyle(.link)
          .help("Try updating Kage on \(host.name) to \(retry) again")
        }
        Button {
          store.send(.update(.dismissOutcome(hostID)))
        } label: {
          Image(systemName: "xmark")
            .accessibilityLabel("Dismiss")
        }
        .buttonStyle(.borderless)
        .help("Dismiss")
      }
    }
  }
}

/// Debug builds in the dev sandbox only: `scripts/dev-sandbox-app.sh remote
/// "update:<host name>"` starts the update to this Mac's version without the
/// confirmation (an agent can't click it). It really updates that host.
/// `update-ask:<host name>` only shows the confirmation.
struct RemoteKageUpdateDebugTrigger: ViewModifier {
  let store: StoreOf<RemoteKageFeature>

  func body(content: Content) -> some View {
    #if DEBUG
      content
        .onAppear { RemoteKageFilesDebugCommands.shared.installIfRequested() }
        .onChange(of: RemoteKageFilesDebugCommands.shared.latest?.sequence) { _, _ in
          guard let command = RemoteKageFilesDebugCommands.shared.latest?.command,
            command.verb == "update" || command.verb == "update-ask",
            let host = store.hosts.first(where: { $0.name == command.argument })
          else { return }
          let version = RemoteKageUpdateRow.localVersion
          let from = store.hostStates[host.id]?.lastSnapshot?.kageVersion
          store.send(.update(.updateTapped(host, from: from, target: version)))
          guard command.verb == "update" else { return }
          store.send(.update(.alert(.presented(.confirm(host, version: version)))))
        }
    #else
      content
    #endif
  }
}
