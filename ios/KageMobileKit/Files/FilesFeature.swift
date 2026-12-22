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

    var video: VideoLoader.Link? { files.pieces.map { VideoLoader.Link(generation: generation, pieces: $0) } }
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
    /// What was written in the tab's chat last has arrived while its file was open.
    var saysSent = false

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

    /// The video on screen. Only the last page shows one.
    var video: FileVideo? {
      guard case .file(.video(let video)) = pages.last?.shown else { return nil }
      return video
    }
  }

  @CasePathable
  public enum Action: Sendable {
    case connectionChanged(Connection)
    case pathChanged([Place])
    case showsHiddenChanged(Bool)
    case showsSourceChanged(Bool)
    case refreshed
    case answered(Answer)
    case videoStopped(VideoStop)
  }

  public init() {}

  public var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .connectionChanged(let connection):
        state.connection = connection
        guard connection.link?.generation != state.open?.generation else { return .none }
        let left = state.open
        state.open = connection.link.map { [source = state.source] in
          OpenFiles(generation: $0.generation, files: source.files(over: $0.link))
        }
        return .merge(playOn(&state, after: left), loadWhatIsMissing(&state))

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

      case .videoStopped(let stop):
        guard state.video == stop.video else { return .none }
        state.pages[state.pages.count - 1].take(stop)
        return .none
      }
    }
    .onChange(of: \.video) { _, video in
      Reduce { state, _ in play(video, over: state.open) }
    }
  }

  private enum Playing: Hashable { case video }

  /// Lasts as long as the video is on screen.
  private func play(_ video: FileVideo?, over open: OpenFiles?) -> Effect<Action> {
    guard let video else { return .cancel(id: Playing.video) }
    return .run { send in
      await withTaskCancellationHandler {
        if let link = open?.video { await video.loader.connected(link) }
        for await end in video.loader.ends { await send(.videoStopped(VideoStop(video: video, reason: .ended(end)))) }
      } onCancel: {
        video.loader.close()
      }
    }
    .cancellable(id: Playing.video, cancelInFlight: true)
  }

  /// A video goes on over the next connection in the version it began with; it isn't loaded again.
  private func playOn(_ state: inout State, after left: OpenFiles?) -> Effect<Action> {
    guard let video = state.video else { return .none }
    guard let open = state.open else {
      return .run { _ in if let left { await video.loader.disconnected(left.generation) } }
    }
    if state.pages[state.pages.count - 1].request == nil {
      state.pages[state.pages.count - 1].shownFrom = open.generation
    }
    return .run { _ in if let link = open.video { await video.loader.connected(link) } }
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
  var isVideo: Bool {
    if case .file(.video) = shown { true } else { false }
  }
}

extension FilesFeature.Page {
  fileprivate mutating func take(_ answer: FilesFeature.Answer) {
    request = nil
    switch answer.result {
    case .success(let shown):
      self.shown = shown
      shownFrom = answer.request.generation
    case .failure(let error):
      if error is RemoteFileError { (shown, shownFrom) = (nil, answer.request.generation) }
      problem = problem(error)
    }
  }

  fileprivate mutating func take(_ stop: VideoStop) {
    switch stop.reason {
    case .ended(let end): (shown, problem) = (nil, problem(end.error))
    case .unplayable: shown = .file(.notShown(size: stop.video.size, .brokenVideo))
    }
  }

  private func problem(_ error: any Error) -> String? {
    switch error {
    case let error as RemoteFileError: error.message(for: place.kind)
    case MacFilesProblem.refused(_, let reason) where DeviceGateRefusal.unknownTarget.message == reason:
      FilesFeature.claudeHasEnded
    case MacFilesProblem.refused(_, let reason) where DeviceGateRefusal.unknownAction.message == reason:
      MacFilesProblem.olderKage.errorDescription
    default: (error as? any LocalizedError)?.errorDescription ?? KageSSHError.closed.errorDescription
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
    case .conflict where self == .fileChanged: "The video changed on the Mac."
    case .conflict: "This conversation is over. The tab has another one now."
    case .badRequest where kind == .folderOrFile: "Only folders, text and images can be shown."
    default: "The Mac couldn't read \(this)."
    }
  }

  private static func saysKageDoesNotAnswer(_ message: String) -> Bool {
    [DeviceGateRefusal.kageNotRunning, .kageUnreadable].contains { $0.message == message }
  }
}
