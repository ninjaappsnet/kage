import ComposableArchitecture
import Foundation
import OSLog
import Testing

@Reducer
private struct Nothing {
  struct State: Equatable {}
  enum Action {}
}

/// Runs in the tests of the Mac app and of the iOS app.
@MainActor
struct OwnLogTests {
  @Test func itIsReadOffTheMainThreadWhileATestStoreIsAlive() async throws {
    let store = TestStore(initialState: Nothing.State()) { Nothing() }
    let wasOnMain = LockIsolated<[Bool]>([])
    let messages = try await OwnLog.messages { _, _ in
      let isOnMain = pthread_main_np() == 1
      wasOnMain.withValue { $0.append(isOnMain) }
      return ["read"]
    }
    #expect(messages == ["read"])
    #expect(wasOnMain.value == [false])
    withExtendedLifetime(store) {}
  }

  @Test func aLineThatComesLateIsWaitedFor() async throws {
    let reads = LockIsolated(0)
    let found = try await OwnLog.arrived(since: Date(), holding: "late") { _, _ in
      reads.withValue {
        $0 += 1
        return $0 < 3 ? [] : ["late"]
      }
    }
    #expect(found == ["late"])
    #expect(reads.value == 3)
  }

  @Test(.timeLimit(.minutes(2))) func aLineIsFoundByItsTimeAndByItsWords() async throws {
    let mark = "kagemark-\(UUID().uuidString)"
    let start = Date()
    Logger(subsystem: "net.ninjaapps.kage.tests", category: "OwnLog").notice("x \(mark, privacy: .public)")
    #expect(try await OwnLog.arrived(since: start, holding: mark) == ["x \(mark)"])
    #expect(try await OwnLog.messages(since: start).contains("x \(mark)"))
    #expect(try await OwnLog.messages(holding: mark) == ["x \(mark)"])
    #expect(try await OwnLog.messages(holding: "\(mark)-not-there").isEmpty)
  }

  @Test func noOtherTestReadsTheLogByItself() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    let opening = "OSLogStore" + "("
    var readers: [String] = []
    for folder in ["supacodeTests", "ios/KageMobileTests", "ios/KageMobileUITests"] {
      let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
      for case let file as URL in try #require(files) where file.pathExtension == "swift" {
        if try String(contentsOf: file, encoding: .utf8).contains(opening) { readers.append(file.lastPathComponent) }
      }
    }
    #expect(readers == ["OwnLog.swift"], "Read the log with OwnLog.messages, which leaves the main thread alone.")
  }
}
