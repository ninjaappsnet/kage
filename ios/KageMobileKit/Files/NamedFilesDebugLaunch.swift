#if DEBUG
  import ComposableArchitecture
  import Foundation
  import UIKit

  /// Opens what a message in the chat on screen names when the app starts, so that a script can look at it without
  /// tapping. The value is "<path the message names>|<path below it>|source"; the last two can be left out, and
  /// "landscape" in place of "source" turns the device on its side.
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
        if parts.last == "landscape" { turnOnItsSide() }
        return
      }
    }

    @MainActor
    private static func turnOnItsSide() {
      for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
      }
    }

    private static func file(_ path: String, in projects: ProjectsFeature.State) -> FilesFeature.NamedFile? {
      let rows = projects.openTab.flatMap { projects.macs[id: $0.mac]?.chat.rows }
      guard let line = rows?.lines.last(where: { $0.files.contains { $0.path == path } }) else { return nil }
      return projects.file(path, namedBy: line.id)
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
