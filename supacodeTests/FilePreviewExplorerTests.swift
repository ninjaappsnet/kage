import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// Drives the real preview, explorer and registry through every order of clicks,
/// keys, closing, reloading, worktree switches, timers and reads up to a bound.
/// The outside misbehaves as the real one can: reads end in any order, with the
/// file or a reason, and a cancelled timer may still wake.
@MainActor
struct FilePreviewExplorerTests {
  private static let userEvents = 4

  @Test func everyOrderEndsOnTheFileWantedLast() async throws {
    var visited: Set<PreviewWorld.State> = []
    var frontier: [[PreviewWorld.Event]] = [[]]
    while !frontier.isEmpty {
      var next: [[PreviewWorld.Event]] = []
      for path in frontier {
        let world = await PreviewWorld.replaying(path)
        if let problem = world.problem {
          Issue.record("\(problem) after:\n\(PreviewWorld.steps(path))")
          return
        }
        if visited.insert(world.state).inserted {
          next += world.possibleEvents(limit: Self.userEvents).map { path + [$0] }
        }
        await world.finish()
      }
      frontier = next
    }
    #expect(visited.count > 1_000)
  }
}

@MainActor
private final class PreviewWorld {
  enum Event: Hashable {
    case click(row: Int)
    case key(FileExplorerNavigation.Key)
    case doubleClick(row: Int)
    case reload
    case showWorktree(Int)
    case timerWakes(Int)
    case readEnds(Int, worktree: Int, fails: Bool)

    var isUsers: Bool {
      switch self {
      case .timerWakes, .readEnds: false
      default: true
      }
    }
  }

  struct State: Hashable {
    struct Worktree: Hashable {
      let shown: String?
      let content: String
      let wanted: String?
      let selected: String?
      let isResting: Bool
    }
    struct Waiting: Hashable {
      let worktree: Int
      let file: String
      let isLatest: Bool
    }

    let current: Int
    let worktrees: [Worktree]
    let timers: [Waiting]
    let reads: [Waiting]
    let userEvents: Int
  }

  private struct Timer {
    let worktree: Int
    let file: String
    let selection: Int
  }

  private static let rows = ["sub", "a.txt", "b.txt"]
  private static let worktreeCount = 2

  private let clock = HeldClock()
  private let previews: FilePreviews
  private let sources: [HeldSource]
  private var models: [FileExplorerModel] = []
  private var browsers: [FileExplorerBrowser] = []
  private var current = 0
  private var userEvents = 0
  private var timers: [Timer] = []
  private var wanted: [String?]
  private var readsStarted: [Int]
  private var selections: [Int]
  private(set) var problem: String?

  nonisolated deinit {}

  private init() {
    previews = FilePreviews(clock: clock)
    sources = (0..<Self.worktreeCount).map { HeldSource(worktree: $0, rows: Self.rows) }
    wanted = Array(repeating: nil, count: Self.worktreeCount)
    readsStarted = Array(repeating: 0, count: Self.worktreeCount)
    selections = Array(repeating: 0, count: Self.worktreeCount)
  }

  static func replaying(_ path: [Event]) async -> PreviewWorld {
    let world = PreviewWorld()
    for worktree in 0..<worktreeCount {
      let model = FileExplorerModel(rootURL: HeldSource.root, source: world.sources[worktree])
      await model.reload()
      world.models.append(model)
      world.browsers.append(FileExplorerBrowser(model: model, preview: world.preview(worktree)))
    }
    for event in path {
      await world.run(event)
      await world.check()
      if world.problem != nil { break }
    }
    return world
  }

  static func steps(_ path: [Event]) -> String {
    path.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
  }

  private func preview(_ worktree: Int) -> FilePreview {
    previews.preview(for: .local(WorktreeID("worktree-\(worktree)")), source: sources[worktree]) { _ in true }
  }

  // MARK: - The events.

  func possibleEvents(limit: Int) -> [Event] {
    var events: [Event] = []
    events += timers.indices.map { .timerWakes($0) }
    for worktree in sources.indices {
      for read in sources[worktree].reads.indices {
        events += [false, true].map { .readEnds(read, worktree: worktree, fails: $0) }
      }
    }
    guard userEvents < limit else { return events }
    events += [.click(row: 1), .click(row: 2), .doubleClick(row: 1), .showWorktree(1 - current)]
    if target(of: .up) != nil { events.append(.key(.up)) }
    if target(of: .down) != nil { events.append(.key(.down)) }
    if preview(current).fileURL != nil { events += [.key(.escape), .reload] }
    return events
  }

  private func target(of key: FileExplorerNavigation.Key) -> String? {
    let selected = models[current].selectedURL.map(\.lastPathComponent).flatMap(Self.rows.firstIndex(of:))
    let index =
      switch (key, selected) {
      case (.up, nil): Self.rows.count - 1
      case (.down, nil): 0
      case (.up, let selected?): selected - 1
      case (.down, let selected?): selected + 1
      default: -1
      }
    return Self.rows.indices.contains(index) ? Self.rows[index] : nil
  }

  private func run(_ event: Event) async {
    if event.isUsers { userEvents += 1 }
    switch event {
    case .click(let row):
      want(Self.rows[row])
      expectRead(of: Self.rows[row], in: current)
      browsers[current].click(node(row), clickCount: 1)
    case .doubleClick(let row):
      want(nil)
      expectRead(of: Self.rows[row], in: current)
      browsers[current].click(node(row), clickCount: 1)
      browsers[current].click(node(row), clickCount: 2)
    case .key(.escape):
      want(nil)
      _ = browsers[current].press(.escape)
    case .key(let key):
      await press(key)
    case .reload:
      let preview = preview(current)
      readsStarted[current] += 1
      Task { await preview.viewer.reloadFromDisk() }
    case .showWorktree(let worktree):
      show(worktree)
    case .timerWakes(let index):
      await wakeTimer(index)
    case .readEnds(let index, let worktree, let fails):
      let isLatest = isLatestRead(index, in: worktree)
      sources[worktree].end(at: index, fails: fails)
      if isLatest { await wait(for: "a read to end") { !self.isLoading(worktree) } }
    }
    await settle()
  }

  /// A file already on screen is read again only after its read failed.
  private func expectRead(of file: String, in worktree: Int) {
    let viewer = preview(worktree).viewer
    guard viewer.fileURL?.lastPathComponent != file || viewer.isUnreadable else { return }
    readsStarted[worktree] += 1
  }

  private func isLatestRead(_ index: Int, in worktree: Int) -> Bool {
    isLoading(worktree) && index == sources[worktree].reads.indices.last
  }

  private func want(_ file: String?) {
    selections[current] += 1
    wanted[current] = file
  }

  private func press(_ key: FileExplorerNavigation.Key) async {
    guard let target = target(of: key) else { return }
    selections[current] += 1
    _ = browsers[current].press(key)
    guard target != Self.rows[0] else { return }
    timers.append(Timer(worktree: current, file: target, selection: selections[current]))
    await wait(for: "a timer to start") { self.clock.sleeping == self.timers.count }
  }

  /// What the explorer does when its worktree leaves the screen and another's
  /// comes on it.
  private func show(_ worktree: Int) {
    preview(current).stopResting()
    selections[current] += 1
    current = worktree
    browsers[worktree] = FileExplorerBrowser(model: models[worktree], preview: preview(worktree))
    models[worktree].syncSelection(toOpenFile: preview(worktree).fileURL)
  }

  private func wakeTimer(_ index: Int) async {
    let timer = timers.remove(at: index)
    clock.wake(index)
    guard timer.selection == selections[timer.worktree] else { return }
    wanted[timer.worktree] = timer.file
    expectRead(of: timer.file, in: timer.worktree)
    await wait(for: "a timer to wake") { !self.preview(timer.worktree).isResting }
  }

  private func node(_ row: Int) -> FileExplorerNode {
    models[current].rows[row].node
  }

  // MARK: - After each event.

  /// Everything runs on the main actor, so a few turns let it come to rest.
  private func settle() async {
    for _ in 0..<12 { await Task.yield() }
  }

  private func wait(for what: String, _ condition: () -> Bool) async {
    for _ in 0..<10_000 {
      if condition() { return }
      await Task.yield()
    }
    problem = "waited in vain for \(what)"
  }

  private func check() async {
    await wait(for: "the reads to start") { self.sources.map(\.readsStarted) == self.readsStarted }
    problem = (0..<Self.worktreeCount).lazy.compactMap { self.problem(in: $0) }.first ?? problem
  }

  private func isLoading(_ worktree: Int) -> Bool {
    preview(worktree).viewer.loadState == .loading
  }

  private func problem(in worktree: Int) -> String? {
    let viewer = preview(worktree).viewer
    let shown = viewer.fileURL?.lastPathComponent
    guard shown == wanted[worktree] else {
      return "worktree \(worktree) shows \(shown ?? "nothing"), wanted \(wanted[worktree] ?? "nothing")"
    }
    switch viewer.loadState {
    case .empty where shown == nil: break
    case .loading where shown != nil:
      guard sources[worktree].reads.last?.file == shown else { return "worktree \(worktree) loads forever" }
    case .loaded where shown.map { HeldSource.text($0, in: worktree) } == viewer.text: break
    case .unreadable(let reason) where shown.map { HeldSource.reason($0) } == reason: break
    default: return "worktree \(worktree) shows \(shown ?? "nothing") with \(viewer.loadState) \(viewer.text)"
    }
    let isWaiting = timers.contains { $0.worktree == worktree && $0.selection == selections[worktree] }
    guard preview(worktree).isResting == isWaiting else {
      return "worktree \(worktree) \(isWaiting ? "forgot" : "still keeps") the file a key reached"
    }
    return nil
  }

  var state: State {
    State(
      current: current,
      worktrees: (0..<Self.worktreeCount).map { worktree in
        let preview = preview(worktree)
        return State.Worktree(
          shown: preview.fileURL?.lastPathComponent, content: "\(preview.viewer.loadState)",
          wanted: wanted[worktree], selected: models[worktree].selectedURL?.lastPathComponent,
          isResting: preview.isResting)
      },
      timers: timers.map {
        State.Waiting(worktree: $0.worktree, file: $0.file, isLatest: $0.selection == selections[$0.worktree])
      },
      reads: sources.indices.flatMap { worktree in
        let reads = sources[worktree].reads
        return reads.indices.map {
          State.Waiting(
            worktree: worktree, file: reads[$0].file,
            isLatest: isLatestRead($0, in: worktree))
        }
      },
      userEvents: userEvents)
  }

  /// Lets every task still waiting go, so none outlives its replay.
  func finish() async {
    for worktree in 0..<Self.worktreeCount { preview(worktree).close() }
    while clock.sleeping > 0 { clock.wake(0) }
    for source in sources {
      while !source.reads.isEmpty { source.end(at: 0, fails: true) }
    }
    await settle()
  }
}

/// A clock whose timers run when told to, also after they were cancelled.
@MainActor
private final class HeldClock: Clock {
  nonisolated struct Instant: InstantProtocol {
    var offset: Duration = .zero
    func advanced(by duration: Duration) -> Self { Self(offset: offset + duration) }
    func duration(to other: Self) -> Duration { other.offset - offset }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
  }

  nonisolated var now: Instant { Instant() }
  nonisolated var minimumResolution: Duration { .zero }
  private var sleepers: [CheckedContinuation<Void, Never>] = []
  var sleeping: Int { sleepers.count }

  nonisolated deinit {}

  @MainActor func sleep(until deadline: Instant, tolerance: Duration?) async throws {
    await withCheckedContinuation { sleepers.append($0) }
  }

  func wake(_ index: Int) {
    sleepers.remove(at: index).resume()
  }
}

/// One worktree's files, each read held until it is told how to end.
@MainActor
private final class HeldSource: FileSystemSource {
  struct Read {
    let file: String
    let continuation: CheckedContinuation<Bool, Never>
  }

  nonisolated static let root = URL(filePath: "/repo", directoryHint: .isDirectory)

  nonisolated let id = FileSystemSourceID(rawValue: "held")
  nonisolated let isLocal = false
  private let worktree: Int
  private let rows: [String]
  private(set) var reads: [Read] = []
  private(set) var readsStarted = 0

  nonisolated deinit {}

  init(worktree: Int, rows: [String]) {
    self.worktree = worktree
    self.rows = rows
  }

  nonisolated static func text(_ file: String, in worktree: Int) -> String { "\(file) of worktree \(worktree)" }
  nonisolated static func reason(_ file: String) -> String {
    FileSystemSourceError.notFound("No such file: \(file)").localizedDescription
  }

  func end(at index: Int, fails: Bool) {
    reads.remove(at: index).continuation.resume(returning: fails)
  }

  @MainActor func list(_ directory: URL, showsHiddenFiles: Bool) throws(FileSystemSourceError)
    -> [FileSystemEntry]
  {
    rows.map { row in
      FileSystemEntry(name: row, kind: row == "sub" ? .directory : .file, size: 1, modificationDate: .distantPast)
    }
  }

  @MainActor func stat(_ url: URL) throws(FileSystemSourceError) -> FileSystemItemInfo {
    FileSystemItemInfo(kind: .file, size: 1, modificationDate: .distantPast)
  }

  @MainActor func read(_ url: URL, maxBytes: Int) async throws(FileSystemSourceError) -> FileSystemReadResult {
    let file = url.lastPathComponent
    readsStarted += 1
    let fails = await withCheckedContinuation { reads.append(Read(file: file, continuation: $0)) }
    if fails { throw .notFound("No such file: \(file)") }
    let data = Data(Self.text(file, in: worktree).utf8)
    return FileSystemReadResult(data: data, size: data.count, modificationDate: .distantPast)
  }

  @MainActor func write(
    _ data: Data, to url: URL, expectedModificationDate: Date?
  ) throws(FileSystemSourceError) -> Date? {
    Issue.record("The preview wrote \(url.path)")
    return nil
  }

  nonisolated func watch(root: URL) -> FileSystemWatch {
    FileSystemWatch(events: AsyncStream { nil }, setWatchedDirectories: { _ in })
  }

  @MainActor func gitStatus(root: URL) throws(FileSystemSourceError) -> GitStatusSnapshot {
    throw .notGit("Not a git repository")
  }
}
