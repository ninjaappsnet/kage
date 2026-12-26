import Foundation
import LocalAuthentication
import OSLog
import Security
import Testing
import UserNotifications

@testable import KageMobileKit

/// Everywhere the app could leave a word, searched for its bytes.
@MainActor
struct Traces {
  enum Place: CaseIterable {
    case file
    case userDefault
    case keychain
    case log
    case notification
    case mac
  }

  let macs: [StandInMac]
  var printed = Printed()
  /// Words left in notifications before and after what is looked at. A list without them says nothing.
  var marksInNotifications: [String] = []

  init(_ macs: [StandInMac]) { self.macs = macs }

  /// The places that hold any of the words.
  func places(holding words: String...) async throws -> Set<Place> {
    var places: Set<Place> = []
    for place in Place.allCases where try await isHeld(words, in: place) { places.insert(place) }
    return places
  }

  func isHeld(_ words: [String], in place: Place) async throws -> Bool {
    let texts: [Data]
    switch place {
    case .file: texts = Self.files.flatMap { [Data($0.path.utf8), (try? Data(contentsOf: $0)) ?? Data()] }
    case .userDefault: texts = [try Self.defaults]
    case .keychain: texts = try Self.keychain.map(\.bytes)
    case .log: return try words.contains(where: printed.holds)
    case .notification: texts = try await notifications
    case .mac: texts = macs.map(\.received)
    }
    return words.contains { word in texts.contains { $0.holds(word) } }
  }

  static let home = URL(filePath: NSHomeDirectory(), directoryHint: .isDirectory)

  static var files: [URL] {
    FileManager.default.enumerator(at: home, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
  }

  private static var defaults: Data {
    get throws {
      try PropertyListSerialization.data(
        fromPropertyList: UserDefaults.standard.dictionaryRepresentation(), format: .binary, options: 0)
    }
  }

  struct Item {
    var name: String
    var bytes: Data
  }

  /// The items of every access group the app may read.
  static var keychain: [Item] {
    get throws {
      let asksNobody = LAContext()
      asksNobody.interactionNotAllowed = true
      let kinds = [
        kSecClassGenericPassword, kSecClassInternetPassword, kSecClassKey, kSecClassCertificate, kSecClassIdentity,
      ]
      return try kinds.flatMap { kind in
        var query: [CFString: Any] = [
          kSecClass: kind, kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true,
          kSecAttrSynchronizable: kSecAttrSynchronizableAny, kSecUseAuthenticationContext: asksNobody,
        ]
        query[kSecReturnData] = kind == kSecClassGenericPassword || kind == kSecClassInternetPassword ? true : nil
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { return [Item]() }
        guard status == errSecSuccess, let rows = result as? [[String: Any]] else {
          throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return rows.map { row in
          let named = [kSecAttrAccessGroup, kSecAttrService, kSecAttrAccount, kSecAttrLabel].map {
            row[$0 as String].map { "\($0)" } ?? ""
          }
          let bytes = row.values.reduce(into: Data("\(row)".utf8)) { $0 += $1 as? Data ?? Data() }
          return Item(name: named.joined(separator: " "), bytes: bytes)
        }
      }
    }
  }

  static func leaveNotification(_ word: String) async throws {
    let center = UNUserNotificationCenter.current()
    let asked = ContinuousClock.now
    #expect(try await center.requestAuthorization(options: [.alert, .provisional]))
    let granted = ContinuousClock.now
    let content = UNMutableNotificationContent()
    content.body = "x \(word)"
    let later = UNTimeIntervalNotificationTrigger(timeInterval: 3_600, repeats: false)
    try await center.accepts(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: later))
    let taken = ContinuousClock.now
    print("NOTIFICATION left at \(Date.now), granted after \(granted - asked), taken \(taken - granted) later")
  }

  private var notifications: [Data] {
    get async throws {
      let asked = ContinuousClock.now
      let center = UNUserNotificationCenter.current()
      let requests = await center.pendingNotificationRequests() + center.deliveredNotifications().map(\.request)
      let all = requests.map { request in
        let content = request.content
        let texts = [
          request.identifier, content.title, content.subtitle, content.body, content.threadIdentifier,
          content.categoryIdentifier, "\(content.userInfo)", "\(content.attachments)",
        ]
        return Data(texts.joined(separator: "\n").utf8)
      }
      let read = marksInNotifications.count { mark in all.contains { $0.holds(mark) } }
      print(
        "NOTIFICATIONS \(all.count) read at \(Date.now), after \(ContinuousClock.now - asked),",
        "\(read) of \(marksInNotifications.count) marks among them")
      try #require(read == marksInNotifications.count, "iOS didn't list every notification")
      return all
    }
  }
}

extension UNUserNotificationCenter {
  /// Adds the request as soon as iOS takes it: right after it granted the permission it can still refuse.
  @MainActor
  fileprivate func accepts(_ request: UNNotificationRequest) async throws {
    let deadline = ContinuousClock.now + .seconds(60)
    let display = DisplayFrames()
    defer { display.stop() }
    for await _ in display.frames {
      do { return try await add(request) } catch  where ContinuousClock.now < deadline { continue }
    }
  }
}

/// What the app has stored, by name. Its own defaults count by their content, not by the file iOS makes for them.
struct Stored: Equatable {
  var files: Set<String>
  var defaults: NSDictionary
  var keychain: [String]

  @MainActor
  static func now() throws -> Stored {
    let app = Bundle.main.bundleIdentifier ?? ""
    let domain = UserDefaults.standard.persistentDomain(forName: app)
    let ownDefaults = "/Library/Preferences/\(app).plist"
    let files = Traces.files.map(\.path).filter { !$0.hasSuffix(ownDefaults) }
    return Stored(
      files: Set(files), defaults: (domain ?? [:]) as NSDictionary,
      keychain: try Traces.keychain.map(\.name).sorted())
  }

  /// What was added, changed or taken away since then, by name and never by content.
  func differences(since then: Stored) -> [String] {
    let newFiles = files.subtracting(then.files).map { "new file \($0)" }
    let goneFiles = then.files.subtracting(files).map { "gone file \($0)" }
    let changedDefaults = keys.union(then.keys).filter { !isSame($0, as: then) }.map { "default \($0)" }
    var items: [String] = []
    for change in keychain.difference(from: then.keychain) {
      switch change {
      case .insert(_, let name, _): items.append("new Keychain item \(name)")
      case .remove(_, let name, _): items.append("gone Keychain item \(name)")
      }
    }
    return newFiles.sorted() + goneFiles.sorted() + changedDefaults.sorted() + items
  }

  /// Without what iOS leaves beside the app's preferences file for a moment, up to seconds after a default changed: a
  /// file named like it with seven more letters or digits.
  @MainActor
  var exceptPreferencesBeingSaved: Stored {
    var rest = self
    rest.files = files.filter { !Self.isPreferencesBeingSaved($0) }
    return rest
  }

  @MainActor
  private static func isPreferencesBeingSaved(_ path: String) -> Bool {
    let file = URL(filePath: path)
    let preferences = Traces.home.appending(path: "Library/Preferences").resolvingSymlinksInPath()
    guard file.deletingLastPathComponent().resolvingSymlinksInPath().path == preferences.path else { return false }
    let own = "\(Bundle.main.bundleIdentifier ?? "").plist.".utf8
    let name = file.lastPathComponent.utf8
    let ending = name.dropFirst(own.count)
    return name.starts(with: own) && ending.count == 7
      && ending.allSatisfy { (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }
  }

  private var keys: Set<String> { Set(defaults.allKeys.compactMap { $0 as? String }) }

  private func isSame(_ key: String, as then: Stored) -> Bool {
    let now = defaults[key] as? NSObject
    let before = then.defaults[key] as? NSObject
    return now == before
  }
}

extension Data {
  /// In UTF-8, or in UTF-16 of either byte order.
  func holds(_ word: String) -> Bool {
    [String.Encoding.utf8, .utf16LittleEndian, .utf16BigEndian].contains { encoding in
      word.data(using: encoding).map { range(of: $0) != nil } ?? false
    }
  }
}

/// What the app printed and logged while something ran: standard output, standard error, where a test run shows the
/// system's log, and that log itself.
@MainActor
struct Printed {
  private var text = ""
  private var start = Date()

  /// The ways to leave a line. One for debugging that goes around `SupaLogger` would not be seen, so no source has it.
  static var ways: [(name: String, leave: (String) -> Void)] {
    let logger = Logger(subsystem: "net.ninjaapps.kage.tests", category: "Planted")
    return [
      ("the system's log", { logger.notice("x \($0, privacy: .public)") }),
      ("a private line", { logger.notice("x \($0)") }),
      ("NSLog", { NSLog("%@", $0) }),
      ("the app's own log", { SupaLogger("Planted").info("x \($0)") }),
      ("the app's own log, for debugging", { SupaLogger("Planted").debug("x \($0)") }),
    ]
  }

  /// Leaves a mark in every way before and after the work, and fails unless all of them are read.
  static func during(_ work: () async throws -> Void) async throws -> Printed {
    let marks = ways.indices.flatMap { ["kagefirst\($0)-\(UUID())", "kagelast\($0)-\(UUID())"] }
    var printed = Printed()
    printed.text = try await caught {
      for (index, way) in ways.enumerated() { way.leave(marks[2 * index]) }
      try await work()
      for (index, way) in ways.enumerated() { way.leave(marks[2 * index + 1]) }
    }
    for (index, mark) in marks.enumerated() {
      #expect(printed.text.contains(mark), "\(ways[index / 2].name) isn't shown")
    }
    for mark in marks.prefix(2) { #expect(try printed.isLogged(mark), "the system's log isn't read") }
    return printed
  }

  func holds(_ word: String) throws -> Bool { try text.contains(word) || isLogged(word) }

  private func isLogged(_ word: String) throws -> Bool {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    let isWanted = NSPredicate(format: "composedMessage CONTAINS %@", word)
    return try store.getEntries(at: store.position(date: start), matching: isWanted).contains { _ in true }
  }

  private static func caught(_ work: () async throws -> Void) async throws -> String {
    let file = URL(filePath: "/tmp/kp-\(UUID().uuidString.prefix(8))")
    try Data().write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let end = open(file.path, O_WRONLY | O_APPEND)
    fflush(nil)
    let own = [STDOUT_FILENO, STDERR_FILENO].map { stream in
      let own = dup(stream)
      dup2(end, stream)
      return (stream, own)
    }
    close(end)
    let result: Result<Void, any Error>
    do { result = .success(try await work()) } catch { result = .failure(error) }
    fflush(nil)
    for (stream, own) in own {
      dup2(own, stream)
      close(own)
    }
    let written = try Data(contentsOf: file)
    try FileHandle.standardOutput.write(contentsOf: written)
    try result.get()
    return try #require(String(bytes: written, encoding: .utf8))
  }
}
