import ConcurrencyExtras
import CoreServices
import Foundation
import Testing

/// Whether macOS told this process of a change in a folder. fseventsd holds events back while the disk is busy without
/// a pause (over a minute, measured on 2026-12-30), so a watcher under test is timed only from then on.
nonisolated final class MacOSFolderEvents: @unchecked Sendable {
  static let longestHold = Duration.seconds(20)

  static func skip(_ unchecked: String) throws -> Never {
    try Test.cancel("macOS held the file event back for \(longestHold), so \(unchecked) was not checked.")
  }

  let reportedChange = LockIsolated(false)
  private let folder: String
  private var stream: FSEventStreamRef?

  init?(folder: String) {
    self.folder = folder
    var context = FSEventStreamContext(
      version: 0,
      info: Unmanaged.passUnretained(self).toOpaque(),
      retain: { info in
        guard let info else { return nil }
        return UnsafeRawPointer(Unmanaged<MacOSFolderEvents>.fromOpaque(info).retain().toOpaque())
      },
      release: { info in
        guard let info else { return }
        Unmanaged<MacOSFolderEvents>.fromOpaque(info).release()
      },
      copyDescription: nil
    )
    let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
      guard let info else { return }
      let events = Unmanaged<MacOSFolderEvents>.fromOpaque(info).takeUnretainedValue()
      let paths = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
      guard paths.contains(where: { $0 == events.folder || $0 == events.folder + "/" }) else { return }
      events.reportedChange.setValue(true)
    }
    guard
      let stream = FSEventStreamCreate(
        nil, callback, &context, [folder] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2,
        FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot))
    else { return nil }
    FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "net.ninjaapps.kage.tests.macos-folder-events"))
    self.stream = stream
    guard FSEventStreamStart(stream) else {
      stop()
      return nil
    }
  }

  func reportChangeInTime() async -> Bool {
    await serveEventually(timeout: Self.longestHold) { reportedChange.value }
  }

  func stop() {
    guard let stream else { return }
    self.stream = nil
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
  }
}
