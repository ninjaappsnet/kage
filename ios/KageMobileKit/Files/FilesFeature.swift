import ComposableArchitecture
import Foundation

/// Looks at files on a Mac: through one worktree's folders, or at what a message of Claude names.
@Reducer
public struct FilesFeature {
  public struct Worktree: Hashable, Sendable {
    var mac: PairedMac.ID
    var name: String
    var path: String
  }

  /// A path a message in a tab's chat names.
  public struct NamedFile: Hashable, Sendable {
    var tab: ProjectsFeature.OpenTab
    var session: String
    var file: DeviceNamedFile
  }

  public struct Place: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
      case folder
      case file
      /// The Mac says which when it is opened.
      case folderOrFile
    }

    var path: String
    var name: String
    var kind: Kind
  }

  public struct Connection: Equatable, Sendable {
    var link: MacConnectionFeature.OpenLink?
    var status: ConnectionStatus?
  }

  public struct OpenFiles: Equatable, Sendable {
    var generation: Int
    var files: MacFiles

    public static func == (first: Self, second: Self) -> Bool { first.generation == second.generation }
  }

  public struct Request: Equatable, Sendable {
    var generation: Int
    var number: Int
  }

  enum Shown: Equatable, Sendable {
    case folder([FileRow])
    case file(FileContent)
  }

  public struct Page: Equatable, Identifiable, Sendable {
    var place: Place
    var shown: Shown?
    var problem: String?
    var request: Request?
    var shownFrom: Int?

    public var id: Place { place }
  }

  public struct Answer: Sendable {
    var place: Place
    var request: Request
    var result: Result<Shown, any Error>
  }

  @ObservableState
  public struct State: Equatable {
    let mac: PairedMac.ID
    /// The tab whose chat names the files, nil for a worktree's.
    let tab: ProjectsFeature.OpenTab?
    let source: MacFilesSource
    var connection = Connection()
    var open: OpenFiles?
    var showsHidden = false
    /// Markdown is shown as it was written, not formatted.
    var showsSource = false
    var pages: [Page]
    var requestsSent = 0

    init(_ worktree: Worktree) {
      (mac, tab, source) = (worktree.mac, nil, .projects)
      pages = [Page(place: Place(path: worktree.path, name: worktree.name, kind: .folder))]
    }

    init(_ named: NamedFile) {
      (mac, tab, source) = (named.tab.mac, named.tab, .named(session: named.session, named.file))
      let name = named.file.path.split(separator: "/").last.map(String.init) ?? named.file.path
      pages = [Page(place: Place(path: named.file.path, name: name, kind: .folderOrFile))]
    }

    var path: [Place] { pages.dropFirst().map(\.place) }

    var root: Place { pages[0].place }

    func page(_ place: Place) -> Page? { pages.first { $0.place == place } }
  }

  @CasePathable
  public enum Action: Sendable {
    case connectionChanged(Connection)
    case pathChanged([Place])
    case showsHiddenChanged(Bool)
    case showsSourceChanged(Bool)
    case refreshed
    case answered(Answer)
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .connectionChanged(let connection):
        state.connection = connection
        guard connection.link?.generation != state.open?.generation else { return .none }
        state.open = connection.link.map { [source = state.source] in
          OpenFiles(generation: $0.generation, files: source.files(over: $0.link))
        }
        return loadWhatIsMissing(&state)

      case .pathChanged(let path):
        let left = state.path.filter { !path.contains($0) }
        state.pages = [state.pages[0]] + path.map { place in state.page(place) ?? Page(place: place) }
        return .concatenate(.merge(left.map { .cancel(id: $0) }), loadWhatIsMissing(&state))

      case .showsHiddenChanged(let showsHidden):
        guard showsHidden != state.showsHidden else { return .none }
        state.showsHidden = showsHidden
        for index in state.pages.indices where state.pages[index].isFolder {
          state.pages[index].shownFrom = nil
          state.pages[index].request = nil
        }
        return loadWhatIsMissing(&state)

      case .showsSourceChanged(let showsSource):
        state.showsSource = showsSource
        return .none

      case .refreshed:
        return load(&state)

      case .answered(let answer):
        guard answer.request.generation == state.open?.generation,
          let index = state.pages.firstIndex(where: { $0.place == answer.place }),
          state.pages[index].request == answer.request
        else { return .none }
        state.pages[index].take(answer)
        return .none
      }
    }
  }

  private func loadWhatIsMissing(_ state: inout State) -> Effect<Action> {
    guard let generation = state.open?.generation, let page = state.pages.last,
      page.request?.generation != generation, page.shownFrom != generation || page.problem != nil
    else { return .none }
    return load(&state)
  }

  private func load(_ state: inout State) -> Effect<Action> {
    guard let open = state.open, let index = state.pages.indices.last else { return .none }
    state.requestsSent += 1
    let request = Request(generation: open.generation, number: state.requestsSent)
    state.pages[index].request = request
    state.pages[index].problem = nil
    return .run { [place = state.pages[index].place, showsHidden = state.showsHidden] send in
      let result = await Result { try await Self.look(at: place, in: open.files, showsHidden: showsHidden) }
      await send(.answered(Answer(place: place, request: request, result: result)))
    }
    .cancellable(id: state.pages[index].place, cancelInFlight: true)
  }

  private static func look(at place: Place, in files: MacFiles, showsHidden: Bool) async throws -> Shown {
    switch place.kind {
    case .folder: .folder(FileRow.rows(try await files.list(place.path, showsHidden), in: place.path))
    case .file: .file(try await FileContent.load(place.path, from: files))
    case .folderOrFile:
      switch try await files.stat(place.path) {
      case let info where info.kind == .dir:
        .folder(FileRow.rows(try await files.list(place.path, showsHidden), in: place.path))
      case let info: .file(try await FileContent.load(place.path, info, from: files))
      }
    }
  }
}

extension MacFilesSource {
  fileprivate func files(over link: MacLink) -> MacFiles {
    switch self {
    case .projects: link.files()
    case .named(let session, let file): link.named(session, file)
    }
  }
}

extension FilesFeature.Page {
  /// Also true for a place the Mac still has to say it about.
  var isFolder: Bool {
    switch (place.kind, shown) {
    case (.folder, _), (.folderOrFile, .folder), (.folderOrFile, nil): true
    case (.file, _), (.folderOrFile, .file): false
    }
  }
}

extension FilesFeature.Page {
  fileprivate mutating func take(_ answer: FilesFeature.Answer) {
    request = nil
    switch answer.result {
    case .success(let shown):
      self.shown = shown
      shownFrom = answer.request.generation
    case .failure(let error as RemoteFileError):
      shown = nil
      shownFrom = answer.request.generation
      problem = error.message(for: place.kind)
    case .failure(MacFilesProblem.refused(_, let reason)) where DeviceGateRefusal.unknownTarget.message == reason:
      problem = FilesFeature.claudeHasEnded
    case .failure(MacFilesProblem.refused(_, let reason)) where DeviceGateRefusal.unknownAction.message == reason:
      problem = "Update Kage on this Mac to see this."
    case .failure(let error):
      problem = (error as? any LocalizedError)?.errorDescription ?? KageSSHError.closed.errorDescription
    }
  }
}

extension FilesFeature {
  fileprivate static let claudeHasEnded = "Claude has ended in this tab, so what it named can't be opened."
}

extension RemoteFileError {
  fileprivate func message(for kind: FilesFeature.Place.Kind) -> String {
    let name = kind == .folder ? "folder" : "file"
    let this = kind == .folderOrFile ? "this" : "this \(name)"
    return switch code {
    case .notFound where kind == .folderOrFile: "There is nothing at this place on the Mac."
    case .notFound: "This \(name) is no longer on the Mac."
    case .permission where message == DeviceGateRefusal.unknownTarget.message: FilesFeature.claudeHasEnded
    case .permission where Self.saysKageDoesNotAnswer(message): message
    case .permission: "The Mac doesn't show \(this) to this device."
    case .conflict: "This conversation is over. The tab has another one now."
    case .badRequest where kind == .folderOrFile: "Only folders, text and images can be shown."
    default: "The Mac couldn't read \(this)."
    }
  }

  private static func saysKageDoesNotAnswer(_ message: String) -> Bool {
    [DeviceGateRefusal.kageNotRunning, .kageUnreadable].contains { $0.message == message }
  }
}
