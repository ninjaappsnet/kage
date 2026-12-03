import Foundation
import SupacodeSettingsShared

/// A not-started remote tab this Mac asked the host to start
/// (`RemoteKageFeature.State.tabStarts`). Modelled in
/// `formal/remote-tab-start/RemoteTabStart.tla`.
nonisolated struct RemoteKageTabStart: Equatable, Sendable {
  enum Phase: Equatable, Sendable {
    /// `kage host tab start` is on its way.
    case sending
    /// The host answered; a snapshot fetched after `afterGeneration` settles it.
    case answered(afterGeneration: Int)
    /// The reason, shown with Retry; nothing starts it again on its own.
    case failed(String)

    var isFailed: Bool {
      if case .failed = self { true } else { false }
    }
  }

  var phase: Phase = .sending
  /// Attach was pressed: attach once a snapshot reports the session running.
  var attachWhenRunning = false
}

/// What the remote detail shows in place of a tab's live terminal.
nonisolated enum RemoteKageTabPreview: Equatable, Sendable {
  enum Retry: Equatable, Sendable {
    case start
    case refresh
  }

  case screen(String)
  case loading
  case starting
  case failed(String, retry: Retry)

  static func resolve(
    tab: HostSnapshot.Tab,
    screen: String?,
    screenError: String?,
    start: RemoteKageTabStart?
  ) -> Self {
    if tab.isSessionRunning == false {
      if case .failed(let reason) = start?.phase { return .failed(reason, retry: .start) }
      return .starting
    }
    if let screen { return .screen(screen) }
    if let screenError { return .failed(screenError, retry: .refresh) }
    return .loading
  }
}

/// `kage host tab start|close` on a host.
nonisolated enum RemoteKageTabCommand {
  enum Action: String, Equatable, Sendable {
    case start
    case close
  }

  static func arguments(action: Action, worktreeID: String, tabID: String) -> [String] {
    ["host", "tab", action.rawValue, "-w", WorktreeStatusQueryResponse.encoded(id: worktreeID), "--tab", tabID]
  }
}

nonisolated enum RemoteKageTabClose {
  /// This Mac can't see whether the host's tab is busy, so "busy" asks too.
  static func needsConfirmation(_ mode: ConfirmCloseTabMode) -> Bool {
    mode != .never
  }
}

/// ⇧⌘A (`AppShortcuts.attachRemoteTab`): Attach, or Detach when attached.
nonisolated enum RemoteKageAttachToggle {
  enum Kind: Equatable, Sendable {
    case attach
    case detach
  }

  static func action(isAttached: Bool, availability: RemoteKageAttachAvailability) -> Kind? {
    if isAttached { return .detach }
    guard case .available = availability else { return nil }
    return .attach
  }

  @MainActor
  static func help(isAttached: Bool, hostName: String, shortcut: AppShortcut?) -> String {
    AppShortcut.helpText(
      isAttached
        ? "Close the live terminal. The session keeps running on \(hostName)."
        : "Open a live terminal on this session over SSH",
      shortcut: shortcut)
  }
}
