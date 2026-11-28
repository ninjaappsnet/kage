import ComposableArchitecture
import ConcurrencyExtras
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

struct RemoteKageUpdateVersionTests {
  @Test func comparesVersionsNumerically() {
    #expect(RemoteKageUpdate.isNewer("1.10.0", than: "1.9.3"))
    #expect(RemoteKageUpdate.isNewer("1.8.0", than: "1.4.1"))
    #expect(RemoteKageUpdate.isNewer("2.0", than: "1.99.99"))
    #expect(!RemoteKageUpdate.isNewer("1.8.0", than: "1.8.0"))
    #expect(!RemoteKageUpdate.isNewer("1.7.0", than: "1.8.0"))
    #expect(!RemoteKageUpdate.isNewer("garbage", than: "1.0.0"))
  }

  @Test func offersThisMacsVersionToAHostThatIsBehindOrTooOldToSay() {
    #expect(RemoteKageUpdate.offer(hostVersion: "1.4.1", hostStatus: .online, localVersion: "1.8.0") == "1.8.0")
    #expect(RemoteKageUpdate.offer(hostVersion: "1.8.0", hostStatus: .online, localVersion: "1.8.0") == nil)
    #expect(RemoteKageUpdate.offer(hostVersion: "1.9.0", hostStatus: .online, localVersion: "1.8.0") == nil)
    // Too old to answer a snapshot at all.
    #expect(RemoteKageUpdate.offer(hostVersion: nil, hostStatus: .needsUpdate, localVersion: "1.8.0") == "1.8.0")
    // Unknown version and nothing saying it is old: no offer.
    #expect(RemoteKageUpdate.offer(hostVersion: nil, hostStatus: .connecting, localVersion: "1.8.0") == nil)
    // Unreachable hosts can't be updated.
    #expect(RemoteKageUpdate.offer(hostVersion: "1.4.1", hostStatus: .offline("x"), localVersion: "1.8.0") == nil)
    // A build that isn't a release version offers nothing.
    #expect(RemoteKageUpdate.offer(hostVersion: "1.4.1", hostStatus: .online, localVersion: "unknown") == nil)
  }

  @Test func downloadsTheTaggedReleaseAssets() {
    #expect(
      RemoteKageUpdate.releaseAssetURL(version: "1.8.0", asset: "Kage.app.zip")
        == "https://github.com/ninjaappsnet/kage/releases/download/v1.8.0/Kage.app.zip")
  }

  @Test func readsTheScriptsOutcome() {
    #expect(RemoteKageUpdate.outcome(fromOutput: "noise\nKAGE_UPDATE_OK\t1.8.0\n", status: 0) == .success("1.8.0"))
    #expect(
      RemoteKageUpdate.outcome(fromOutput: "KAGE_UPDATE_ERROR\tThe download doesn't match.\n", status: 1)
        == .failure(RemoteKageUpdateError(message: "The download doesn't match.")))
    #expect(
      RemoteKageUpdate.outcome(fromOutput: "", status: 255)
        == .failure(RemoteKageUpdateError(message: "Couldn't reach the host.")))
    #expect(
      RemoteKageUpdate.outcome(fromOutput: "", status: 3)
        == .failure(RemoteKageUpdateError(message: "The update stopped without saying why (exit 3).")))
  }

  @Test func runsOverTheSharedConnectionWithoutATTY() throws {
    let host = RemoteKageHost(name: "Mini", username: "me", address: "mini.tail.ts.net")
    let invocation = try RemoteKageUpdate.invocation(host: host, version: "1.8.0").get()
    #expect(invocation.arguments.contains("-T"))
    #expect(!invocation.arguments.contains("-tt"))
    #expect(invocation.arguments.last?.contains("/Applications/Kage.app") == true)
    let unsafe = RemoteKageHost(name: "Bad", username: "me", address: "-oProxyCommand=x")
    #expect(throws: RemoteKageUpdateError.self) {
      try RemoteKageUpdate.invocation(host: unsafe, version: "1.8.0").get()
    }
  }
}

/// The update script, run for real on this Mac against temporary app bundles,
/// with relaunching off. Nonisolated: waiting on processes must not block the main actor.
nonisolated struct RemoteKageUpdateScriptTests {
  private struct Fixture {
    let base: URL
    var installed: URL { base.appending(path: "Applications/Kage.app") }
    var zip: URL { base.appending(path: "release/Kage.app.zip") }
    var sums: URL { base.appending(path: "release/checksums.json") }
  }

  private static func shell(_ command: String) async throws -> RemotePasteProcess.Result {
    try await RemotePasteProcess.run(
      executableURL: URL(filePath: "/bin/sh"), arguments: ["-c", command], input: Data())
  }

  private static func fakeApp(at url: URL, version: String, marker: String) throws {
    let contents = url.appending(path: "Contents")
    try FileManager.default.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
    let plist = try PropertyListSerialization.data(
      fromPropertyList: ["CFBundleShortVersionString": version, "CFBundleExecutable": "Kage"], format: .xml, options: 0)
    try plist.write(to: contents.appending(path: "Info.plist"))
    try Data(marker.utf8).write(to: contents.appending(path: "MacOS/Kage"))
  }

  /// A release folder holding `app` zipped plus a checksums.json for it.
  private static func makeRelease(_ fixture: Fixture, from app: URL, checksum: String? = nil) async throws {
    try FileManager.default.createDirectory(
      at: fixture.zip.deletingLastPathComponent(), withIntermediateDirectories: true)
    let zipped = try await shell(
      "/usr/bin/ditto -c -k --keepParent '\(app.path)' '\(fixture.zip.path)'")
    #expect(zipped.status == 0)
    let sha = try await shell("/usr/bin/shasum -a 256 '\(fixture.zip.path)' | cut -d' ' -f1")
    let digest =
      checksum ?? (String(bytes: sha.stdout, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let json = """
      {
        "assets": {
          "Kage.app.zip": {
            "sha256": "\(digest)",
            "size": 1
          }
        },
        "tag": "v1"
      }
      """
    try Data(json.utf8).write(to: fixture.sums)
  }

  private static func run(_ fixture: Fixture, version: String) async throws -> (String, Int32) {
    let arguments = RemoteKageUpdate.arguments(
      version: version,
      zipURL: fixture.zip.absoluteString,
      checksumsURL: fixture.sums.absoluteString,
      installPath: fixture.installed.path,
      relaunch: false
    )
    let result = try await RemotePasteProcess.run(
      executableURL: URL(filePath: "/usr/bin/env"),
      arguments: ["PATH=/usr/bin:/bin:/usr/sbin:/sbin"] + arguments,
      input: Data()
    )
    return (String(bytes: result.stdout, encoding: .utf8) ?? "", result.status)
  }

  private static func makeFixture() throws -> Fixture {
    let base = URL(fileURLWithPath: "/private/tmp").appending(path: "kage-update-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: base.appending(path: "Applications"), withIntermediateDirectories: true)
    return Fixture(base: base)
  }

  private static func marker(_ app: URL) -> String? {
    (try? Data(contentsOf: app.appending(path: "Contents/MacOS/Kage"))).flatMap { String(bytes: $0, encoding: .utf8) }
  }

  @Test func aDownloadThatDoesNotMatchTheChecksumChangesNothing() async throws {
    let fixture = try Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }
    try Self.fakeApp(at: fixture.installed, version: "1.0.0", marker: "old")
    let staged = fixture.base.appending(path: "staged/Kage.app")
    try Self.fakeApp(at: staged, version: "1.1.0", marker: "new")
    try await Self.makeRelease(fixture, from: staged, checksum: String(repeating: "0", count: 64))

    let (output, status) = try await Self.run(fixture, version: "1.1.0")

    #expect(status != 0)
    #expect(
      RemoteKageUpdate.outcome(fromOutput: output, status: status)
        == .failure(RemoteKageUpdateError(message: "The download doesn't match the release checksum.")))
    #expect(Self.marker(fixture.installed) == "old")
  }

  @Test func anAppWithoutAValidSignatureIsRefused() async throws {
    let fixture = try Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }
    try Self.fakeApp(at: fixture.installed, version: "1.0.0", marker: "old")
    let staged = fixture.base.appending(path: "staged/Kage.app")
    try Self.fakeApp(at: staged, version: "1.1.0", marker: "new")
    try await Self.makeRelease(fixture, from: staged)

    let (output, status) = try await Self.run(fixture, version: "1.1.0")

    #expect(status != 0)
    #expect(
      RemoteKageUpdate.outcome(fromOutput: output, status: status)
        == .failure(RemoteKageUpdateError(message: "The new Kage's signature doesn't verify.")))
    #expect(Self.marker(fixture.installed) == "old")
  }

  @Test func aDifferentVersionThanAskedIsRefused() async throws {
    let fixture = try Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }
    try Self.fakeApp(at: fixture.installed, version: "1.0.0", marker: "old")
    let staged = fixture.base.appending(path: "staged/Kage.app")
    try Self.fakeApp(at: staged, version: "1.0.5", marker: "new")
    try await Self.makeRelease(fixture, from: staged)

    let (output, status) = try await Self.run(fixture, version: "1.1.0")

    #expect(
      RemoteKageUpdate.outcome(fromOutput: output, status: status)
        == .failure(RemoteKageUpdateError(message: "The download is Kage 1.0.5, not 1.1.0.")))
    #expect(Self.marker(fixture.installed) == "old")
  }

  /// With a signed, notarized Kage on this Mac (not on CI), a copy of it goes
  /// through every check and replaces the installed copy.
  /// Opt-in (`TEST_RUNNER_KAGE_UPDATE_SIGNED_APP_TEST=1`) so CI runners never copy their Kage around.
  @Test(
    .enabled(
      if: ProcessInfo.processInfo.environment["KAGE_UPDATE_SIGNED_APP_TEST"] == "1"
        && FileManager.default.fileExists(atPath: "/Applications/Kage.app/Contents/Info.plist")))
  func aSignedReleaseReplacesTheInstalledApp() async throws {
    let fixture = try Self.makeFixture()
    defer { try? FileManager.default.removeItem(at: fixture.base) }
    let real = URL(filePath: "/Applications/Kage.app")
    let version = try #require(
      Bundle(url: real)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    let staged = fixture.base.appending(path: "staged/Kage.app")
    #expect(try await Self.shell("/usr/bin/ditto '\(real.path)' '\(staged.path)'").status == 0)
    #expect(try await Self.shell("/usr/bin/ditto '\(real.path)' '\(fixture.installed.path)'").status == 0)
    try Data("installed-copy".utf8).write(to: fixture.installed.appending(path: "Contents/kage-update-marker"))
    try await Self.makeRelease(fixture, from: staged)

    let (output, status) = try await Self.run(fixture, version: version)

    #expect(RemoteKageUpdate.outcome(fromOutput: output, status: status) == .success(version), "\(output)")
    #expect(
      !FileManager.default.fileExists(atPath: fixture.installed.appending(path: "Contents/kage-update-marker").path))
    #expect(FileManager.default.fileExists(atPath: fixture.installed.appending(path: "Contents/Info.plist").path))
  }
}

@MainActor
struct RemoteKageUpdateFeatureTests {
  private static let host = RemoteKageHost(
    id: UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!, name: "Mini", username: "me", address: "mini")

  @Test(.dependencies) func updatingAsksFirstThenRunsAndReportsBack() async {
    let calls = LockIsolated<[String]>([])
    let store = TestStore(initialState: RemoteKageUpdateFeature.State()) {
      RemoteKageUpdateFeature()
    } withDependencies: {
      $0.remoteKageUpdateClient.update = { host, version in
        calls.withValue { $0.append("\(host.name) \(version)") }
        return version
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.updateTapped(Self.host, from: "1.4.1", target: "1.8.0"))
    #expect(store.state.alert != nil)
    #expect(store.state.confirmingHostID == Self.host.id)
    #expect(calls.value.isEmpty)

    await store.send(.alert(.presented(.confirm(Self.host, version: "1.8.0"))))
    await store.receive(\.finished)
    await store.receive(\.delegate.hostUpdated)
    #expect(calls.value == ["Mini 1.8.0"])
    #expect(store.state.confirmingHostID == nil)
    #expect(store.state.inProgress.isEmpty)
    #expect(store.state.outcomes[Self.host.id] == .updated("1.8.0"))
  }

  @Test(.dependencies) func aFailedUpdateSaysWhy() async {
    let store = TestStore(initialState: RemoteKageUpdateFeature.State()) {
      RemoteKageUpdateFeature()
    } withDependencies: {
      $0.remoteKageUpdateClient.update = { _, _ in throw RemoteKageUpdateError(message: "Nope.") }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.updateTapped(Self.host, from: nil, target: "1.8.0"))
    await store.send(.alert(.presented(.confirm(Self.host, version: "1.8.0"))))
    await store.receive(\.finished)
    #expect(store.state.outcomes[Self.host.id] == .failed("Nope."))
    #expect(store.state.inProgress.isEmpty)
  }

  @Test(.dependencies) func aHostAlreadyUpdatingIsNotStartedTwice() async {
    var state = RemoteKageUpdateFeature.State()
    state.inProgress[Self.host.id] = "1.8.0"
    let store = TestStore(initialState: state) {
      RemoteKageUpdateFeature()
    } withDependencies: {
      $0.remoteKageUpdateClient.update = { _, _ in
        Issue.record("Unexpected update")
        return ""
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.updateTapped(Self.host, from: "1.4.1", target: "1.8.0"))
    await store.send(.alert(.presented(.confirm(Self.host, version: "1.8.0"))))
  }
}

@MainActor
struct RemoteKageUpdateWiringTests {
  @Test(.dependencies) func anUpdatedHostIsPolledAtOnce() async {
    let host = RemoteKagePollingFixtures.host
    var state = RemoteKageFeature.State()
    state.$file.withLock { $0 = RemoteKageHostsFile(hosts: [host]) }
    let fetches = LockIsolated(0)
    let store = TestStore(initialState: state) {
      RemoteKageFeature()
    } withDependencies: {
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0.remoteKageClient.snapshot = { _ in
        fetches.withValue { $0 += 1 }
        return RemoteKagePollingFixtures.snapshot(tabs: [])
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    await store.send(.update(.delegate(.hostUpdated(host.id))))
    await store.receive(\.snapshotResponse)
    #expect(fetches.value == 1)
  }
}

struct RemoteKageUpdateRowTests {
  @Test func showsTheOfferProgressAndOutcome() {
    #expect(
      RemoteKageUpdateRow.Display.make(
        hostVersion: "1.4.1", status: .online, localVersion: "1.8.0", inProgress: nil, outcome: nil)
        == .offer(from: "1.4.1", target: "1.8.0"))
    #expect(
      RemoteKageUpdateRow.Display.make(
        hostVersion: "1.4.1", status: .online, localVersion: "1.8.0", inProgress: "1.8.0", outcome: nil)
        == .updating(target: "1.8.0"))
    #expect(
      RemoteKageUpdateRow.Display.make(
        hostVersion: "1.4.1", status: .online, localVersion: "1.8.0", inProgress: nil, outcome: .failed("Nope."))
        == .failed("Nope.", retry: "1.8.0"))
    // Updated: shown until the host reports the new version.
    #expect(
      RemoteKageUpdateRow.Display.make(
        hostVersion: "1.4.1", status: .connecting, localVersion: "1.8.0", inProgress: nil, outcome: .updated("1.8.0"))
        == .updated(target: "1.8.0"))
    #expect(
      RemoteKageUpdateRow.Display.make(
        hostVersion: "1.8.0", status: .online, localVersion: "1.8.0", inProgress: nil, outcome: .updated("1.8.0"))
        == nil)
    #expect(
      RemoteKageUpdateRow.Display.make(
        hostVersion: "1.8.0", status: .online, localVersion: "1.8.0", inProgress: nil, outcome: nil) == nil)
  }
}
