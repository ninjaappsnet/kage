import ConcurrencyExtras
import CryptoKit
import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import Security
import Testing

@testable import supacode

/// A Keychain made of a dictionary.
nonisolated final class MadeUpKeychain: Sendable {
  let queries = LockIsolated<[String]>([])
  let stored = LockIsolated<Data?>(nil)
  let added = LockIsolated<[String: String]>([:])
  let status = LockIsolated<OSStatus?>(nil)

  var items: KeychainItems {
    KeychainItems(
      add: { query in
        let words = Dictionary(uniqueKeysWithValues: query.map { ("\($0.key)", "\($0.value)") })
        let data = query[kSecValueData] as? Data
        return self.note("add", query) {
          self.added.setValue(words)
          self.stored.setValue(data)
          return errSecSuccess
        }
      },
      copy: { query in
        let status = self.note("copy", query) { self.stored.value == nil ? errSecItemNotFound : errSecSuccess }
        return (status, status == errSecSuccess ? self.stored.value : nil)
      },
      update: { query, change in
        let data = change[kSecValueData] as? Data
        return self.note("update", query) {
          guard self.stored.value != nil else { return errSecItemNotFound }
          self.stored.setValue(data)
          return errSecSuccess
        }
      },
      delete: { query in
        self.note("delete", query) {
          guard self.stored.value != nil else { return errSecItemNotFound }
          self.stored.setValue(nil)
          return errSecSuccess
        }
      })
  }

  private func note(_ call: String, _ query: [CFString: Any], _ body: () -> OSStatus) -> OSStatus {
    let service = query[kSecAttrService] as? String ?? ""
    let isSynced = query[kSecAttrSynchronizable] as? Bool ?? true
    queries.withValue { $0.append("\(call) \(service)\(isSynced ? " synced" : "")") }
    return status.value ?? body()
  }
}

@MainActor
struct PushKeyStoreTests {
  private static let repositoryRoot = URL(filePath: #filePath, directoryHint: .notDirectory)
    .deletingLastPathComponent().deletingLastPathComponent()

  // MARK: - The Keychain.

  @Test func theKeyStaysOnThisMac() throws {
    let keychain = MadeUpKeychain()
    let store = PushKeychain(service: "made-up", items: keychain.items)
    #expect(try store.load() == nil)
    let (first, second) = (try MadeUpAppleKey.make(), try MadeUpAppleKey.make())
    try store.save(first)
    #expect(try store.load() == first)
    #expect(
      keychain.added.value["\(kSecAttrAccessible)"] == "\(kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)")
    try store.save(second)
    #expect(try store.load() == second)
    try store.remove()
    #expect(try store.load() == nil)
    try store.remove()
    #expect(keychain.queries.value.allSatisfy { $0.hasSuffix(" made-up") })
  }

  @Test func aRefusalOfTheKeychainIsSaid() throws {
    let keychain = MadeUpKeychain()
    let store = PushKeychain(service: "made-up", items: keychain.items)
    keychain.status.setValue(errSecInteractionNotAllowed)
    let problem = PushKeychain.Problem(status: errSecInteractionNotAllowed)
    #expect(throws: problem) { try store.load() }
    #expect(throws: problem) { try store.save(MadeUpAppleKey.make()) }
    #expect(throws: problem) { try store.remove() }
  }

  @Test func neitherTestsNorTheSandboxReachTheKeychain() async throws {
    let release = "net.ninjaapps.kage"
    let sandbox = "net.ninjaapps.kage.devsandbox"
    #expect(
      PushKeyPlace.choose(environment: [:], bundleIdentifier: release)
        == .keychain(service: release + ".apple-push-key"))
    let inTests = ["XCTestConfigurationFilePath": "/tmp/x"]
    #expect(PushKeyPlace.choose(environment: inTests, bundleIdentifier: release) == .memory)
    #expect(PushKeyPlace.choose(environment: ["KAGE_SANDBOX_HOME": "/tmp/h"], bundleIdentifier: release) == .memory)
    #expect(PushKeyPlace.choose(environment: [:], bundleIdentifier: sandbox) == .memory)
    #expect(PushKeyPlace.choose(environment: [:], bundleIdentifier: nil) == .memory)
    let here = PushKeyPlace.choose(
      environment: ProcessInfo.processInfo.environment, bundleIdentifier: Bundle.main.bundleIdentifier)
    #expect(here == .memory)
    let keychain = MadeUpKeychain()
    let client = PushKeyPlace.memory.client(keychain.items)
    let key = try MadeUpAppleKey.make()
    try await client.save(key)
    #expect(try await client.load() == key)
    try await client.remove()
    #expect(try await client.load() == nil)
    #expect(keychain.queries.value.isEmpty)
  }

  @Test func onlyTheKeyStoreNamesTheKeychain() throws {
    let folder = Self.repositoryRoot.appending(path: "supacode/Features/DeviceAccess")
    let walker = try #require(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
    let files = walker.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    #expect(files.count > 10)
    for file in files {
      let source = try String(contentsOf: file, encoding: .utf8)
      let name = file.lastPathComponent
      if name != "PushKeyStore.swift" { #expect(!source.contains("SecItem"), "\(name)") }
      if name != "ApplePush.swift" { #expect(!source.contains("URLSession"), "\(name)") }
      for word in [".pem", "PrivateKey"] where !["ApplePush.swift", "PushLive.swift"].contains(name) {
        #expect(!source.contains(word), "\(name) mentions \(word)")
      }
    }
  }

  @Test func theDependenciesOfATestFail() async {
    @Dependency(\.pushKeyClient) var keys
    @Dependency(\.applePushClient) var apple
    @Dependency(\.pushSettingsClient) var settings
    await withKnownIssue { _ = try await keys.load() }
    await withKnownIssue { try await keys.remove() }
    await withKnownIssue { _ = try await settings.load() }
    await withKnownIssue { try await settings.removeKey() }
    await withKnownIssue {
      let token = try ApplePushToken(key: MadeUpAppleKey.make(), now: PushBench.start)
      let request = PushRequest(
        id: UUID(), delivery: PushDelivery(event: UUID(), device: UUID()), registrationID: UUID(), token: Data(),
        environment: .production, collapseID: UUID(), expiresAt: PushBench.start, body: Data())
      _ = await apple.send(request, token)
    }
  }

  // MARK: - The file from Apple.

  @Test func onlyAKeyOfApplesKindIsTaken() throws {
    let file = Data(P256.Signing.PrivateKey().pemRepresentation.utf8)
    #expect(throws: Never.self) { try ApplePushKey.pem(in: file) }
    for wrong in [
      Data(), Data("hello".utf8), Data([0xFF, 0xFE]), file + Data(repeating: 10, count: 10_000),
      Data(P256.Signing.PrivateKey().publicKey.pemRepresentation.utf8),
      Data(P384.Signing.PrivateKey().pemRepresentation.utf8),
    ] {
      #expect(throws: ApplePushKey.Problem.notAKey) { try ApplePushKey.pem(in: wrong) }
    }
    for id in ["", "ABC123DEF", "ABC123DEFGH", "abc123defg", "ABC 23DEFG", "ÄBC123DEFG"] {
      #expect(throws: ApplePushKey.Problem.keyID) { try ApplePushKey(file: file, keyID: id, teamID: "TEAM123456") }
      #expect(throws: ApplePushKey.Problem.teamID) { try ApplePushKey(file: file, keyID: "ABC123DEFG", teamID: id) }
    }
    #expect(ApplePushKey.keyID(inFileName: "AuthKey_ABC123DEFG.p8") == "ABC123DEFG")
    #expect(ApplePushKey.keyID(inFileName: "AuthKey_ABC123DEFG (1).p8") == nil)
    #expect(ApplePushKey.keyID(inFileName: "key.p8") == nil)
  }

  // MARK: - At launch.

  @Test func nothingStartsInTheTestHost() throws {
    #expect(!PushLaunch.shouldRun(environment: ["XCTestConfigurationFilePath": "/tmp/x"]))
    #expect(!PushLaunch.shouldRun(environment: ProcessInfo.processInfo.environment))
    #expect(PushLaunch.shouldRun(environment: [:]))
    let app = try String(
      contentsOf: Self.repositoryRoot.appending(path: "supacode/App/supacodeApp.swift"), encoding: .utf8)
    #expect(app.components(separatedBy: "PushLaunch.run()").count == 2)
    let live = try String(
      contentsOf: Self.repositoryRoot.appending(path: "supacode/Features/DeviceAccess/Push/PushLive.swift"),
      encoding: .utf8)
    let words = live.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    #expect(
      words.contains(
        "func run() { guard shouldRun(environment: ProcessInfo.processInfo.environment) else { return } "
          + "start(home: DeviceAccessLive.app.home)")
    )
  }

  // MARK: - The whole path.

  /// The number itself, what Apple's file wraps it in, and that file.
  private static func spellings(_ key: P256.Signing.PrivateKey) throws -> [Data] {
    let lines = key.pemRepresentation.split(separator: "\n").dropFirst().dropLast().joined()
    return [key.rawRepresentation, try #require(Data(base64Encoded: lines)), Data(key.pemRepresentation.utf8)]
  }

  @Test func theSearchSeesTheKeyHoweverItIsWritten() throws {
    nonisolated struct Wrapped: Encodable { var file: Data }
    let signing = P256.Signing.PrivateKey()
    let secrets = try Self.spellings(signing)
    let pem = signing.pemRepresentation
    let key = try MadeUpAppleKey.make(signing)
    let encoder = JSONEncoder()
    let written = [
      "AuthKey_ABC123DEFG.p8": Data(pem.utf8), "with CRLF": Data(pem.replacing("\n", with: "\r\n").utf8),
      "JSON": try encoder.encode(key),
      "JSON in JSON": try encoder.encode(String(bytes: encoder.encode(key), encoding: .utf8)),
      "file in JSON": try encoder.encode(Wrapped(file: Data(pem.utf8))),
      "indented": Data(String(customDumping: key).utf8), "one line": Data(secrets[1].base64EncodedString().utf8),
      "number": secrets[0], "hex": Data(DevicePushAddress.hex(secrets[0]).utf8),
    ]
    for (name, data) in written { #expect(secrets.contains { HomeFiles.holds(Data("x ".utf8) + data, $0) }, "\(name)") }
    let other = try Self.spellings(P256.Signing.PrivateKey())
    for (name, data) in written { #expect(!other.contains { HomeFiles.holds(data, $0) }, "\(name)") }
  }

  @Test(.dependencies, .timeLimit(.minutes(2)))
  func keyAndTokenAreWhereTheyBelongAndNowhereElse() async throws {
    let host = try DeviceGateHost()
    defer { host.shutdown() }
    let apple = try await AppleStandIn.start()
    defer { apple.stop() }
    let device = try host.addDevice()
    let phone = PushPhone()
    let signing = P256.Signing.PrivateKey()
    let keychain = MadeUpKeychain()
    let keys = PushKeychain(service: "made-up", items: keychain.items).client
    let settings = PushSettingsClient.live(home: host.paths.home, keys: keys, keyChanged: {})
    let file = host.root.appending(path: "AuthKey_ABC123DEFG.p8")
    try Data(signing.pemRepresentation.utf8).write(to: file)
    try await settings.checkFile(file)
    try await settings.addKey(file, MadeUpAppleKey.keyID, MadeUpAppleKey.teamID)

    var said: [DeviceGateRun] = []
    let register = "kage1 push-register " + (try phone.address().arguments.joined(separator: " "))
    said.append(try await host.gate(register, as: device, .typing))
    said.append(try await host.gate(register + " x", as: device, .typing))
    said.append(try await host.gate("kage1 snapshot", as: device, .view))

    let bench = try PushBench()
    let session = ApplePushSession(server: { _ in apple.url })
    bench.keys = keys
    bench.reply.setValue { await session.send($0, $1) }
    bench.launch(storage: .live(home: host.paths.home))
    apple.answers(503)
    await bench.say(.question)
    #expect(try await host.eventually { !apple.calls.isEmpty })
    said.append(try await host.kage(["host", "device", "list"]))
    said.append(try await host.kage(["host", "device", "list", "--json"]))
    let shown = String(customDumping: try await settings.load())
    let devices = DeviceAccessLive(
      home: host.paths.home, cliPath: "/opt/kage", host: DeviceAccessLive.app.host, isRemoteLoginOn: { _ in true })
    let listed = String(customDumping: try await devices.client.devices())

    let secrets = try Self.spellings(signing)
    let files = try HomeFiles.all(in: host.paths.home)
    let record = host.paths.registry.lastPathComponent
    #expect(files.contains { $0.url.lastPathComponent == "push-outbox.json" })
    #expect(files.contains { $0.url.lastPathComponent == record && $0.holds(phone.token) && $0.holds(phone.publicKey) })
    for file in files {
      let name = file.url.lastPathComponent
      #expect(!secrets.contains(where: file.holds), "\(name)")
      if name != record { #expect(!file.holds(phone.token) && !file.holds(phone.publicKey), "\(name)") }
      for word in ["Which colour", "colours"] { #expect(file.data.range(of: Data(word.utf8)) == nil, "\(name)") }
    }
    let lines = said.flatMap { [$0.output, $0.error] } + bench.logged + [shown, listed]
    for line in lines {
      for word in secrets + [phone.token, phone.publicKey] { #expect(!HomeFiles.holds(Data(line.utf8), word)) }
    }
    for word in secrets + [phone.publicKey] { #expect(!HomeFiles.holds(apple.everything, word)) }
    let call = try #require(apple.calls.first)
    #expect(call.path.hasSuffix(DevicePushAddress.hex(phone.token)))
    #expect(!HomeFiles.holds(call.body + Data(call.headers.values.joined(separator: "\n").utf8), phone.token))
    #expect(try phone.open(call.body).text == "Which colour? (Red · Green)")
    #expect(try #require(keychain.stored.value).count > 200)
    #expect(secrets.contains { HomeFiles.holds(keychain.stored.value ?? Data(), $0) })

    let outbox = try #require(files.first { $0.url.lastPathComponent == "push-outbox.json" })
    let mode = try FileManager.default.attributesOfItem(atPath: outbox.url.path(percentEncoded: false))
    #expect(mode[.posixPermissions] as? Int == 0o600)
  }

  @Test func dotfilesSyncLeavesKagesOwnFolderAlone() {
    for root in DotfilesSyncRoot.defaults(kageConfigPath: ".config/kage") {
      #expect(root.localPath != ".kage" && !root.localPath.hasPrefix(".kage/"), "\(root.repoPrefix)")
    }
  }
}
