import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

extension PairedPhone {
  struct LogEntry: Decodable, Equatable {
    var deviceID: String
    var event: String
    var action: String?
    var target: String?
  }

  func openLink(limits: MacFilesChannel.Limits = MacFilesChannel.Limits()) async throws -> MacLink {
    try await MacLink.open(mac.endpoint, key: keys.view.signingKey, fileLimits: limits)
  }

  var gateLog: [LogEntry] {
    get throws {
      let log = try Data(contentsOf: bench.folder.appending(path: "h/.kage/device-log.ndjson"))
      return try log.split(separator: UInt8(ascii: "\n")).map { try JSONDecoder().decode(LogEntry.self, from: $0) }
        .filter { $0.deviceID == deviceID.uuidString.lowercased() }
    }
  }

  func gateActions(on path: String) throws -> [String] {
    try gateLog.filter { $0.target == path }.compactMap(\.action)
  }
}

struct ProjectFolder {
  let url: URL

  init(_ bench: KageE2E, in project: String = "app") throws {
    url = bench.folder.appending(path: "projects/\(project)/\(UUID().uuidString)", directoryHint: .notDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  var path: String { url.path(percentEncoded: false) }

  func path(_ name: String) -> String { path + "/" + name }

  @discardableResult
  func file(_ name: String, _ contents: Data = Data("x".utf8)) throws -> String {
    let path = path(name)
    try FileManager.default.createDirectory(
      atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try #require(FileManager.default.createFile(atPath: path, contents: contents))
    return path
  }

  func folder(_ name: String) throws {
    try FileManager.default.createDirectory(atPath: path(name), withIntermediateDirectories: true)
  }

  func link(_ name: String, to target: String) throws {
    try FileManager.default.createSymbolicLink(atPath: path(name), withDestinationPath: target)
  }

  func remove(_ name: String) throws { try FileManager.default.removeItem(atPath: path(name)) }
}

/// The projects reducer over the real connection to the bench's Mac.
@MainActor
final class BrowsingPhone {
  let paired: PairedPhone
  let store: StoreOf<ProjectsFeature>

  init(_ paired: PairedPhone, link: MacLinkClient = .liveValue) {
    self.paired = paired
    store = Store(initialState: ProjectsFeature.State()) {
      ProjectsFeature()
    } withDependencies: {
      $0.continuousClock = ContinuousClock()
      $0.deviceKeys = DeviceKeysClient(keys: { paired.keys })
      $0.macLink = link
      $0.terminalScreens = RecordedScreens().client
      $0.pairedMacList = PairedMacList(keychain: MemoryMacsKeychain().client, service: "test")
    }
    store.send(.macsRead([paired.mac]))
    store.send(.onScreenChanged(true))
  }

  nonisolated deinit {}

  var state: ProjectsFeature.State { store.withState { $0 } }
  var files: FilesFeature.State? { state.files }
  var content: FilePageContent? { files.flatMap { files in files.pages.last.map { FilePageContent($0, in: files) } } }

  func browse(_ folder: ProjectFolder, within seconds: Double = 20) async throws {
    store.send(.filesTapped(FilesFeature.Worktree(mac: paired.mac.id, name: "main", path: folder.path)))
    try await settles(within: seconds)
  }

  func open(_ name: String, within seconds: Double = 20) async throws {
    let files = try #require(files)
    guard case .folder(let rows) = files.pages.last?.shown else { throw MacProblem(reason: "no folder is shown") }
    let place = try #require(rows.first { $0.name == name }?.place, "\(name) can't be opened")
    store.send(.files(.presented(.pathChanged(files.path + [place]))))
    try await settles(within: seconds)
  }

  func back() async throws {
    store.send(.files(.presented(.pathChanged(Array(try #require(files).path.dropLast())))))
    try await settles()
  }

  func send(_ action: FilesFeature.Action) async throws {
    store.send(.files(.presented(action)))
    try await settles()
  }

  func settles(within seconds: Double = 20) async throws {
    try await becomes(within: seconds) { state in
      guard let files = state.files, let page = files.pages.last else { return false }
      return page.request == nil && (page.shown != nil || page.problem != nil)
    }
  }

  func becomes(within seconds: Double = 20, _ condition: @escaping (ProjectsFeature.State) -> Bool) async throws {
    let (outcomes, outcome) = AsyncStream.makeStream(of: Bool.self)
    let watching = store.publisher.sink { if condition($0) { outcome.yield(true) } }
    defer { watching.cancel() }
    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { outcome.yield(false) }
    var outcomeOrNil = outcomes.makeAsyncIterator()
    let happened = await outcomeOrNil.next() ?? false
    try #require(happened, "the app never got there: \(String(describing: content))")
  }
}
