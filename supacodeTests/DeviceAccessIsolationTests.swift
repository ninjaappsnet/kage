import ComposableArchitecture
import ConcurrencyExtras
import Foundation
import Testing

@testable import supacode

@MainActor
struct DeviceAccessIsolationTests {
  private static let repositoryRoot = URL(filePath: #filePath, directoryHint: .notDirectory)
    .deletingLastPathComponent().deletingLastPathComponent()
  private static let featureFolder = repositoryRoot.appending(path: "supacode/Features/DeviceAccess")
  private static let liveClientFile = "DeviceAccessClient.swift"
  private static let pushLiveFile = featureFolder.appending(path: "Push/PushLive.swift")
  private static let pushLiveTokens: Set = [
    "DeviceRegistry", "DeviceRegistry(", "DevicePaths", "Data(contentsOf", "DeviceAccessLive", "liveValue",
  ]
  private static let diskTokens = [
    "DeviceRegistry", "DevicePairing(", "DevicePairingHostInfo", "DevicePaths", "FileManager", "NSHomeDirectory",
    "homeDirectory", "authorized_keys", ".ssh", ".kage", "Data(contentsOf", "write(to", "DeviceAccessLive", "liveValue",
  ]

  private nonisolated static func swiftFiles(in folder: URL) throws -> [URL] {
    let walker = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
    return walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
  }

  private nonisolated static func resolvedPath(_ url: URL) -> String {
    url.resolvingSymlinksInPath().path(percentEncoded: false)
  }

  @Test func theTestValueFailsEveryEndpoint() async {
    @Dependency(\.deviceAccessClient) var client
    let id = UUID()
    await withKnownIssue { _ = try await client.devices() }
    await withKnownIssue { try await client.removeDevice(id) }
    await withKnownIssue { _ = try await client.startPairing() }
    await withKnownIssue { _ = try await client.confirmPairing(id, "123456") }
    await withKnownIssue { try await client.cancelPairing(id) }
    await withKnownIssue { try await client.sweepExpiredPairings() }
  }

  @Test func theFeatureReachesTheMacOnlyThroughTheClient() async throws {
    let phone = PairedDevice(
      id: UUID(), name: "Phone", viewKey: try DeviceGateHost.makeKey(), typingKey: try DeviceGateHost.makeKey(),
      addedAt: Date(timeIntervalSince1970: 1_800_000_000))
    let offer = DeviceAccessOffer(id: UUID(), inviteText: "kage-pair:x", expiresAt: .distantFuture)
    let calls = LockIsolated<[String]>([])
    let record: @Sendable (String) -> Void = { name in calls.withValue { $0.append(name) } }
    let client = DeviceAccessClient(
      devices: {
        record("devices")
        return [phone]
      },
      removeDevice: { _ in record("removeDevice") },
      startPairing: {
        record("startPairing")
        return offer
      },
      confirmPairing: { _, _ in
        record("confirmPairing")
        return phone
      },
      cancelPairing: { _ in record("cancelPairing") },
      sweepExpiredPairings: { record("sweepExpiredPairings") }
    )
    let store = TestStore(initialState: DeviceSettingsFeature.State()) {
      DeviceSettingsFeature()
    } withDependencies: {
      $0.deviceAccessClient = client
      $0.continuousClock = TestClock()
      $0.date = .constant(Date(timeIntervalSince1970: 1_800_000_000))
    }
    store.exhaustivity = .off
    await store.send(.task)
    await store.send(.sweepOnLaunch)
    await store.send(.addDeviceTapped)
    await store.skipReceivedActions()
    await store.send(.codeChanged("123456"))
    await store.send(.confirmTapped)
    await store.skipReceivedActions()
    await store.send(.addDeviceTapped)
    await store.skipReceivedActions()
    await store.send(.cancelTapped)
    await store.send(.removeTapped(phone))
    await store.send(.alert(.presented(.confirmRemove(phone.id))))
    await store.skipReceivedActions()
    await store.finish()
    #expect(
      Set(calls.value) == [
        "devices", "sweepExpiredPairings", "startPairing", "confirmPairing", "cancelPairing",
        "removeDevice",
      ])
  }

  private static func isAllowed(_ token: String, in file: URL) -> Bool {
    resolvedPath(file) == resolvedPath(pushLiveFile) && pushLiveTokens.contains(token)
  }

  @Test func theNotificationsUseNoMoreOfTheMacThanTheyNeed() throws {
    let source = try String(contentsOf: Self.pushLiveFile, encoding: .utf8)
    for token in Self.pushLiveTokens { #expect(source.contains(token), "\(token) needs no exception any more") }
    let calls = source.matches(of: /\bregistry\.(\w+)/).map { String($0.1) }
    #expect(Set(calls) == ["devices", "whileFree", "endPush"])
    let uses = source.matches(of: /DeviceAccessLive\.([\w.]+)/).map { String($0.1) }
    #expect(Set(uses) == ["app.home"])
    let registries = source.matches(of: /DeviceRegistry\(([^\n]*)/).map { String($0.1) }
    #expect(registries == ["paths: paths)", "paths: DevicePaths(home: home))"])
    let reads = source.matches(of: /Data\(contentsOf: ([^)]+)\)/).map { String($0.1) }
    #expect(reads == ["$0", "url"])
  }

  @Test func onlyTheLiveClientFileTouchesDisk() throws {
    let files = try Self.swiftFiles(in: Self.featureFolder).filter { $0.lastPathComponent != Self.liveClientFile }
    #expect(files.count >= 4)
    for file in files {
      let source = try String(contentsOf: file, encoding: .utf8)
      for token in Self.diskTokens where !Self.isAllowed(token, in: file) {
        #expect(!source.contains(token), "\(file.lastPathComponent) mentions \(token)")
      }
    }
  }

  @Test func noOtherAppFileBuildsTheRegistryOrPairing() throws {
    let folders = ["supacode/Features", "supacode/App", "supacode/Clients", "supacode/Domain"]
    for folder in folders {
      for file in try Self.swiftFiles(in: Self.repositoryRoot.appending(path: folder)) {
        guard file.lastPathComponent != Self.liveClientFile else { continue }
        let source = try String(contentsOf: file, encoding: .utf8)
        for token in [
          "DeviceRegistry(", "DevicePairing(", "DevicePairingHostInfo.", "DeviceAccessLive", "DeviceAccessClient.live",
        ] where !Self.isAllowed(token, in: file) {
          #expect(!source.contains(token), "\(file.lastPathComponent) mentions \(token)")
        }
      }
    }
  }

  @Test func noOtherAppFileNamesATypeOfTheDeviceGate() throws {
    let gateFolder = Self.repositoryRoot.appending(path: "supacode/DeviceGate")
    let declaration = /(?m)^(?:nonisolated |final )*(?:struct|enum|class|actor|func|let|var) (\w+)/
    var names: Set<String> = []
    for file in try Self.swiftFiles(in: gateFolder) {
      let source = try String(contentsOf: file, encoding: .utf8)
      names.formUnion(source.matches(of: declaration).map { String($0.1) })
    }
    #expect(names.isSuperset(of: ["DevicePairing", "DeviceRegistry", "DevicePaths", "PrivateFile"]))
    let own = [gateFolder, Self.featureFolder].map(Self.resolvedPath)
    for folder in ["supacode", "SupacodeSettingsShared", "SupacodeSettingsFeature"] {
      for file in try Self.swiftFiles(in: Self.repositoryRoot.appending(path: folder))
      where !own.contains(where: Self.resolvedPath(file).hasPrefix) {
        let source = try String(contentsOf: file, encoding: .utf8)
        let words = Set(source.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init))
        #expect(words.intersection(names).sorted() == [], "\(file.lastPathComponent)")
      }
    }
  }

  @Test func theListOfDevicesLeavesOutWhereNotificationsGo() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let device = try host.addDevice()
    try DeviceRegistry(paths: host.paths).changePush(.register(PushPhone().address()), of: device.id)
    let live = DeviceAccessLive(
      home: host.paths.home, cliPath: "/opt/kage", host: DeviceAccessLive.app.host, isRemoteLoginOn: { _ in true })
    #expect(try await live.client.devices() == [device])
  }

  @Test func theLaunchSweepSkipsTheTestHost() {
    #expect(
      !DeviceAccessLaunchSweep.shouldRun(environment: ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]))
    #expect(DeviceAccessLaunchSweep.shouldRun(environment: [:]))
    var swept = 0
    DeviceAccessLaunchSweep.run { swept += 1 }
    #expect(swept == 0)
  }

  @Test func nobodyCanHandTheLaunchSweepAnotherEnvironment() throws {
    let source = try String(
      contentsOf: Self.featureFolder.appending(path: "DeviceAccessLaunchSweep.swift"), encoding: .utf8)
    let functions = source.split(separator: "func ").dropFirst().map { $0.prefix { $0 != "{" } }
    let takingAnEnvironment = functions.filter { $0.contains("environment") }
    #expect(takingAnEnvironment.map { $0.prefix { $0 != "(" } } == ["shouldRun"])
    #expect(functions.map { $0.prefix { $0 != "(" } } == ["shouldRun", "run"])
    let words = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    #expect(
      words.contains("{ guard shouldRun(environment: ProcessInfo.processInfo.environment) else { return } sweep() }"))
  }

  @Test func theAppSweepsOnLaunchThroughTheGuard() throws {
    let guarded = "DeviceAccessLaunchSweep.run { appStore.send(.deviceSettings(.sweepOnLaunch)) }"
    var guardedCalls = 0
    for folder in ["supacode/App", "supacode/Features", "supacode/Clients", "supacode/Domain", "supacode/Commands"] {
      for file in try Self.swiftFiles(in: Self.repositoryRoot.appending(path: folder))
      where !["DeviceAccessLaunchSweep.swift", "DeviceSettingsFeature.swift"].contains(file.lastPathComponent) {
        let source = try String(contentsOf: file, encoding: .utf8)
        guardedCalls += source.split(separator: guarded, omittingEmptySubsequences: false).count - 1
        let rest = source.replacing(guarded, with: "")
        for token in ["sweepOnLaunch", "DeviceAccessLaunchSweep"] {
          #expect(!rest.contains(token), "\(file.lastPathComponent) mentions \(token) outside the guarded call")
        }
      }
    }
    #expect(guardedCalls == 1)
  }
}
