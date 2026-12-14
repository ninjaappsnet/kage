import Foundation

/// The read-only preview of one file beside a worktree's terminal. A click shows
/// its file at once; a file reached with a key is read once the selection rested
/// on it. Ordering is modelled in `formal/file-preview/FilePreview.tla`.
@MainActor
@Observable
final class FilePreview {
  static let restDelay: Duration = .milliseconds(150)

  let viewer: FileViewerModel

  var fileURL: URL? { viewer.fileURL }

  @ObservationIgnored private let clock: any Clock<Duration>
  /// Opens a file in an editable tab and answers whether it could.
  @ObservationIgnored var openTab: (URL) -> Bool
  @ObservationIgnored private var rest: Rest?

  /// Whether a key's file still waits for the selection to rest.
  var isResting: Bool { rest != nil }

  private struct Rest {
    let token: UUID
    let timer: Task<Void, Never>
  }

  nonisolated deinit {}

  init(
    source: any FileSystemSource,
    clock: any Clock<Duration> = ContinuousClock(),
    openTab: @escaping (URL) -> Bool
  ) {
    viewer = FileViewerModel(source: source, isReadOnly: true)
    self.clock = clock
    self.openTab = openTab
  }

  /// Shows `url` now. The file already on screen stays as it is unless it could
  /// not be read.
  func show(_ url: URL) {
    stopResting()
    guard fileURL != url.standardizedFileURL || viewer.isUnreadable else { return }
    viewer.startOpening(url)
  }

  /// A key moved the selection onto `url`: shown once it rested there.
  func reach(_ url: URL) {
    stopResting()
    let token = UUID()
    let rested = clock.timer(for: Self.restDelay)
    let timer = Task { [weak self] in
      await rested()
      guard let self, rest?.token == token else { return }
      show(url)
    }
    rest = Rest(token: token, timer: timer)
  }

  /// The selection moved on before it rested, or the explorer went away.
  func stopResting() {
    rest?.timer.cancel()
    rest = nil
  }

  func close() {
    stopResting()
    viewer.close()
  }

  /// The preview gives way to the tab, and stays when there is none.
  func openInTab(_ url: URL) {
    guard openTab(url) else { return }
    close()
  }

  func openShownFileInTab() {
    guard let fileURL else { return }
    openInTab(fileURL)
  }
}

nonisolated extension Clock where Duration == Swift.Duration {
  /// Runs from now, not from when its task gets to run.
  fileprivate func timer(for duration: Duration) -> @Sendable () async -> Void {
    let end = now.advanced(by: duration)
    return { try? await sleep(until: end, tolerance: nil) }
  }
}
