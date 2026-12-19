#if DEBUG
  import ComposableArchitecture
  import Foundation

  /// Opens what a message in the chat on screen names when the app starts, so that a script can look at it without
  /// tapping. The value is "<path the message names>|<path below it>|source"; the last two can be left out.
  public enum NamedFilesDebugLaunch {
    static let environmentKey = "KageDebugNamedFile"

    @MainActor
    public static func deliver(to store: StoreOf<AppFeature>) async {
      let value = ProcessInfo.processInfo.environment[environmentKey] ?? ""
      let parts = value.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
      guard let path = parts.first, !path.isEmpty else { return }
      for await projects in store.publisher.projects.values {
        guard let named = file(path, in: projects) else { continue }
        store.send(.projects(.namedFileTapped(named)))
        let below = places(parts.dropFirst().first ?? "", in: path)
        if !below.isEmpty { store.send(.projects(.named(.presented(.pathChanged(below))))) }
        store.send(.projects(.named(.presented(.showsSourceChanged(parts.last == "source")))))
        return
      }
    }

    private static func file(_ path: String, in projects: ProjectsFeature.State) -> FilesFeature.NamedFile? {
      guard let tab = projects.openTab, let mac = projects.macs[id: tab.mac], let rows = mac.chat.rows,
        let session = mac.snapshot?.tab(tab.tab)?.claudeSession,
        let entry = rows.entries.last(where: { names(path, $0) })
      else { return nil }
      let file = DeviceNamedFile(conversation: rows.conversation, entry: entry.id, path: path)
      return FilesFeature.NamedFile(tab: tab, session: session, file: file)
    }

    private static func names(_ path: String, _ entry: DeviceChatEntry) -> Bool {
      switch entry.kind {
      case .assistant(let text): text.contains("`\(path)`") || text.contains("`\(path)/`")
      case .step(_, _, let summary): summary.contains(path)
      default: false
      }
    }

    private static func places(_ below: String, in path: String) -> [FilesFeature.Place] {
      let names = below.split(separator: "/").map(String.init)
      return names.indices.map { index in
        FilesFeature.Place(
          path: ([path] + names[...index]).joined(separator: "/"), name: names[index],
          kind: index < names.count - 1 || below.hasSuffix("/") ? .folder : .file)
      }
    }
  }
#endif
