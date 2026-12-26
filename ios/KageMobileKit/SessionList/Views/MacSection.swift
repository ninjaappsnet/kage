import ComposableArchitecture
import SwiftUI

/// A Mac's heading with what it says of itself. Its projects follow as sections of their own.
struct MacSection: View {
  let store: StoreOf<ProjectsFeature>
  let mac: MacSessions
  let quiet: String?
  let onStart: () -> Void
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Section {
      if let status = mac.status {
        ConnectionStatusRow(
          status: status, onTryAgain: { store.send(.macs(.element(id: mac.id, action: .tryAgainTapped))) },
          onForget: { store.send(.forgetTapped(mac.id)) })
      }
      if !mac.reportsNews { OlderMacNotice() }
      if let quiet {
        QuietNote(text: quiet, onStart: onStart)
      } else if let notice = mac.notice {
        Text(notice)
          .foregroundStyle(.secondary)
      }
    } header: {
      Group {
        if textSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 8) {
            name
            options
          }
        } else {
          HStack(alignment: .firstTextBaseline) {
            name
            Spacer(minLength: 8)
            options
          }
        }
      }
      .padding(.top, 12)
    }
  }

  @ViewBuilder private var name: some View {
    if mac.canFold {
      FoldingName(mac: mac) {
        store.send(.sessionList(.foldChanged(mac.id, isFolded: !mac.isFolded)), animation: .default)
      }
    } else {
      Text(mac.name)
        .font(.title3.bold())
        .foregroundStyle(Color.primary)
    }
  }

  private var options: some View {
    Menu("Options for \(mac.name)", systemImage: "ellipsis.circle") {
      Button("Notifications…", systemImage: "bell") { store.send(.push(.settingsShown(mac.id))) }
      Button("Forget This Mac", systemImage: "trash", role: .destructive) { store.send(.forgetTapped(mac.id)) }
        .disabled(mac.isForgetting)
    }
    .labelStyle(.iconOnly)
    .help("Notifications from \(mac.name), or forget it")
  }
}

private struct FoldingName: View {
  let mac: MacSessions
  let onTap: () -> Void

  var body: some View {
    Button(action: onTap) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: "chevron.right")
          .font(.caption.weight(.semibold))
          .rotationEffect(.degrees(mac.isFolded ? 0 : 90))
          .foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 2) {
          Text(mac.name)
            .font(.title3.bold())
            .foregroundStyle(Color.primary)
            .multilineTextAlignment(.leading)
          if let hidden = mac.hidden {
            Text(hidden)
              .font(.caption)
              .foregroundStyle(Color.secondary)
          }
        }
        Spacer(minLength: 0)
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel([mac.name, mac.hidden].compactMap(\.self).joined(separator: ", "))
    .accessibilityValue(mac.isFolded ? "Folded" : "Open")
    .accessibilityAddTraits(.isHeader)
    .help(mac.isFolded ? "Show the sessions of \(mac.name)" : "Fold \(mac.name)")
  }
}

private struct ConnectionStatusRow: View {
  let status: ConnectionStatus
  let onTryAgain: () -> Void
  let onForget: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ConnectionStatusLine(status: status)
      if status.isStopped {
        ViewThatFits(in: .horizontal) {
          HStack { buttons }
          VStack(alignment: .leading) { buttons }
        }
        .buttonStyle(.bordered)
      }
    }
  }

  @ViewBuilder private var buttons: some View {
    Button("Try Again", action: onTryAgain)
      .help("Connect to this Mac again")
    Button("Forget This Mac", role: .destructive, action: onForget)
      .help("Remove this Mac from this device")
  }
}

struct ConnectionStatusLine: View {
  let status: ConnectionStatus

  var body: some View {
    HStack(spacing: 8) {
      if status.isWorking { ProgressView() }
      Text(status.text)
        .font(.callout)
        .foregroundStyle(status.isStopped ? .primary : .secondary)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(status.text)
  }
}
