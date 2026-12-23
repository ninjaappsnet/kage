import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

/// A made-up project with one file, what Claude Code would hand Kage's hook to change it, and a record of every place
/// Kage asks macOS for.
nonisolated struct ClaudeChangeSample: Sendable {
  static let text = "one\ntwo\n"

  let made: ClaudeChangeProject
  let asked = LockIsolated<[String]>([])
  let path: String
  let message: Data
  let isNew: Bool

  init(isNew: Bool = false) throws {
    made = try ClaudeChangeProject()
    self.isNew = isNew
    try made.scratch.makeDirectory("home/project/src")
    path = made.project + "/src/" + (isNew ? "new.txt" : "a.txt")
    if !isNew { try Data(Self.text.utf8).write(to: URL(filePath: path)) }
    message = try JSONSerialization.data(
      withJSONObject: isNew
        ? ClaudeChangeProject.message("Write", ["file_path": path, "content": Self.text])
        : ClaudeChangeProject.message(
          "Edit", ["file_path": path, "old_string": "two", "new_string": "three", "replace_all": false]))
  }

  var folder: String { made.project + "/src" }

  var calls: MacGuardedPlaces.Calls {
    let calls = MacGuardedPlaces.Calls.live(home: made.home, users: made.scratch.path)
    return MacGuardedPlaces.Calls(
      look: { [asked] path in
        asked.withValue { $0.append(path) }
        return calls.look(path)
      },
      target: { [asked] path in
        asked.withValue { $0.append(path) }
        return calls.target(path)
      },
      home: calls.home, users: calls.users)
  }

  var read: ClaudeChangeAccess.Read { ClaudeChangeAccess.reading(with: calls) }

  var reader: ClaudeFileChangeReader { ClaudeFileChangeReader(project: made.project, calls: calls) }

  func access() throws -> ClaudeChangeAccess { try read(message, made.project).get() }

  /// The change as a card shows it.
  var change: ClaudeChange {
    ClaudeChange(
      place: path, kind: isNew ? .created : .edited, places: 1,
      lineCount: .init(before: isNew ? 0 : 2, after: 2), lacksLastLineEnd: .init(before: false, after: false),
      hunks: isNew
        ? [[.comes(1, "one"), .comes(2, "two")]]
        : [[.stays(before: 1, after: 1, "one"), .goes(2, "two"), .comes(2, "three")]],
      stays: isNew ? [] : [.init(before: 1...1, after: 1...1)], blankDifferences: [])
  }

  func put(_ text: String) throws { try Data(text.utf8).write(to: URL(filePath: path)) }

  func remove() { made.remove() }
}

@MainActor
extension ClaudeRequests {
  func ask(_ sample: ClaudeChangeSample, id: UUID = UUID(), from hook: FakeHookConnection) throws -> UUID {
    #expect(ask(id: id, tab: ClaudeQuestionSamples.tab, change: try sample.access(), from: hook.connection))
    return id
  }
}
