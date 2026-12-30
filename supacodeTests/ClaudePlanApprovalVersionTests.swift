import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// Which versions of Claude Code count as tried, on made-up files in temporary folders, and what Kage makes of them.
nonisolated struct PlanVersionsFile: CustomTestStringConvertible, Sendable {
  var testDescription: String
  var made: @Sendable (_ folder: URL, _ file: URL) throws -> Void

  init(_ description: String, _ made: @escaping @Sendable (_ folder: URL, _ file: URL) throws -> Void) {
    (testDescription, self.made) = (description, made)
  }

  static let whole = #"["2.1.358","2.1.360"]"#

  static func holding(_ description: String, _ text: String, _ mode: mode_t = 0o600) -> Self {
    Self(description) { _, file in try put(text, mode, at: file) }
  }

  static func put(_ text: String, _ mode: mode_t = 0o600, at file: URL) throws {
    try Data(text.utf8).write(to: file)
    try #require(chmod(file.path(percentEncoded: false), mode) == 0)
  }

  static let offeringNothing: [Self] = [
    Self("missing") { _, _ in },
    holding("empty", ""),
    holding("no version in it", "[]"),
    holding("cut off", #"["2.1.358""#),
    holding("an object", #"{"tried":["2.1.358"]}"#),
    holding("more than versions", #"["2.1.358","2.1.358-beta"]"#),
    holding("a number among them", #"["2.1.358",3]"#),
    holding("a pattern", #"["2.1.358","*"]"#),
    holding("too long", "[" + String(repeating: " ", count: 16 << 10) + #""2.1.358"]"#),
    holding("readable by the group", whole, 0o640),
    holding("readable by others", whole, 0o604),
    holding("writable by the group", whole, 0o620),
    holding("writable by others", whole, 0o602),
    Self("a link") { folder, file in
      let other = folder.appending(path: "other.json")
      try put(whole, at: other)
      try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
    },
    Self("a named pipe") { _, file in try #require(mkfifo(file.path(percentEncoded: false), 0o600) == 0) },
    Self("a folder") { _, file in
      try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
    },
  ]
}

@MainActor
struct ClaudePlanApprovalVersionTests {
  private static let version = ClaudePlanFileSample.version

  private nonisolated static func versions(
    _ made: PlanVersionsFile, of owner: uid_t = getuid(), in mode: mode_t = 0o700
  ) throws -> [String] {
    let folder = FileManager.default.temporaryDirectory.appending(path: "plan-versions-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    try #require(chmod(folder.path(percentEncoded: false), mode) == 0)
    try made.made(folder, folder.appending(path: "claude-plan-versions.json", directoryHint: .notDirectory))
    return ClaudePlanVersions(folder: folder, owner: owner).all()
  }

  @Test(arguments: [mode_t(0o700), 0o755, 0o777]) func theOwnersFileHoldsItsVersions(_ folder: mode_t) throws {
    let file = PlanVersionsFile.holding("whole", PlanVersionsFile.whole)
    #expect(try Self.versions(file, in: folder) == ["2.1.358", "2.1.360"])
  }

  @Test(.timeLimit(.minutes(1)), arguments: PlanVersionsFile.offeringNothing)
  func anyOtherFileHoldsNone(_ made: PlanVersionsFile) throws {
    #expect(try Self.versions(made).isEmpty)
  }

  @Test func anotherOwnersFileHoldsNone() throws {
    let file = PlanVersionsFile.holding("whole", PlanVersionsFile.whole)
    #expect(try Self.versions(file, of: getuid() + 1).isEmpty)
  }

  @Test func nothingInKageWritesTheFileOrNamesItElsewhere() throws {
    var naming: Set<String> = []
    for folder in ["supacode", "supacode-cli", "SupacodeSettingsShared", "SupacodeSettingsFeature", "ios"] {
      let root = KageSources.root.appending(path: folder)
      let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
      for case let file as URL in files where file.pathExtension == "swift" && !file.path().contains("/.build/") {
        let source = try String(contentsOf: file, encoding: .utf8)
        guard source.contains("claude-plan-versions") || source.contains("ClaudePlanVersions(") else { continue }
        naming.insert(file.lastPathComponent)
      }
    }
    #expect(naming == ["ClaudePlanVersions.swift", "ClaudePlanApprovalAccess.swift"])
    for name in ["DeviceGate/ClaudePlanVersions.swift", "Features/DeviceAccess/ClaudePlanApprovalAccess.swift"] {
      let source = try String(contentsOf: KageSources.root.appending(path: "supacode/" + name), encoding: .utf8)
      for token in ["O_WRONLY", "O_RDWR", "O_CREAT", "write(", "rename(", "FileManager", "JSONEncoder"] {
        #expect(!source.contains(token), "\(name) has \(token)")
      }
    }
  }

  @Test(arguments: [ClaudeModeAfterPlan.alwaysAsks, .changesFiles])
  func aModeThatMayAskLessIsOfferedOnlyOnATriedVersion(_ mode: ClaudeModeAfterPlan) throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage(mode, tried: ["2.1.357", "2.1.3580"])
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    #expect(kage.listed == [.untried(version: Self.version)])
    let early = ClaudeRequestAnswer.approve(id, mode)
    sample.asked.setValue([])
    #expect(kage.answer(early) == .refused)
    #expect(sample.asked.value.isEmpty && hook.answers.isEmpty && !hook.wasClosed)
    kage.tried = [Self.version]
    #expect(kage.listed == [.offered(mode)])
    #expect(kage.answer(early) == .refused, "a tap that was refused stays refused")
    #expect(kage.answer(.approve(id, mode)) == .sent)
  }

  @Test func aVersionThatIsNoLongerTriedRefusesTheTap() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage(.alwaysAsks, tried: [Self.version])
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    #expect(kage.listed == [.offered(.alwaysAsks)])
    kage.tried = []
    #expect(kage.answer(.approve(id, .alwaysAsks)) == .refused)
    #expect(hook.answers.isEmpty && !hook.wasClosed)
    #expect(kage.listed == [.untried(version: Self.version)])
  }

  @Test(arguments: [nil, "2.1.358-beta", "", "2.1.358 "]) func aClaudeWithoutAWholeVersionIsUntriedWithoutOne(
    _ version: String?
  ) throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage(.alwaysAsks, tried: [Self.version, version ?? "", ""])
    let id = try kage.ask(try sample.access(version), from: FakeHookConnection())
    #expect(kage.listed == [.untried(version: nil)])
    #expect(kage.answer(.approve(id, .alwaysAsks)) == .refused)
  }

  @Test(arguments: [nil, "2.1.358-beta", "2.1.999"]) func autoIsOfferedOnEveryVersion(_ version: String?) throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage(.auto)
    let id = try kage.ask(try sample.access(version), from: FakeHookConnection())
    #expect(kage.listed == [.offered(.auto)])
    #expect(kage.answer(.approve(id)) == .sent)
  }

  /// A card stands with auto on a version that wasn't tried, and the choice changes under it, and back.
  @Test func aCardLosesItsButtonWithTheChoiceAndGetsItBack() throws {
    let sample = try ClaudePlanFileSample()
    defer { sample.remove() }
    let kage = ApprovingKage(.auto)
    let hook = FakeHookConnection()
    let id = try kage.ask(try sample.access(), from: hook)
    #expect(kage.listed == [.offered(.auto)])
    for mode in [ClaudeModeAfterPlan.alwaysAsks, .changesFiles] {
      kage.mode = mode
      #expect(kage.listed == [.untried(version: Self.version)])
      #expect(kage.answer(.approve(id, .auto)) == .otherMode)
    }
    kage.mode = .auto
    #expect(kage.listed == [.offered(.auto)])
    #expect(hook.answers.isEmpty && !hook.wasClosed)
  }

  @Test func theWordsBelowTheChoiceNameWhatWasTried() {
    let how = """
      To try it, run scripts/trial-claude-plan.sh from Kage's source in a terminal of your own; it asks before it \
      starts.
      """
    let none = "Not tried on this Mac yet. " + how
    let untried = "The installed Claude Code 2.1.360 wasn't tried. Until it is, plans are approved in the terminal."
    let nothingToOffer = "Until a version is tried, plans are approved in the terminal."
    let free = """
      Auto is offered on every version; on one that wasn't tried Claude may ask more than the button says.
      """
    let words = { (mode: ClaudeModeAfterPlan, tried: [String], installed: String?) in
      Array(ClaudePlanApprovalWords.below(mode, tried: tried, installed: installed).dropFirst(mode.explanation.count))
    }
    #expect(words(.alwaysAsks, [], nil) == [none, free, nothingToOffer])
    #expect(words(.changesFiles, [], nil) == [none, free, nothingToOffer])
    #expect(words(.auto, [], nil) == [none, free])
    #expect(words(.alwaysAsks, ["2.1.358"], nil) == ["Tried on this Mac with Claude Code 2.1.358.", free])
    #expect(words(.auto, ["2.1.358"], "2.1.360") == ["Tried on this Mac with Claude Code 2.1.358.", free])
    #expect(
      words(.alwaysAsks, ["2.1.360", "2.1.358"], "2.1.360")
        == ["Tried on this Mac with Claude Code 2.1.358 and 2.1.360.", free])
    #expect(
      words(.changesFiles, ["2.1.99", "2.1.358", "2.1.100", "2.1.99"], "2.1.360")
        == ["Tried on this Mac with Claude Code 2.1.99, 2.1.100 and 2.1.358.", free, untried + " " + how])
    #expect(words(.alwaysAsks, [], "2.1.360") == [none, free, untried])
  }

  @Test(
    arguments: [
      ("2.1.358 (Claude Code)\n", "2.1.358"), ("2.1.358\n", "2.1.358"), ("", nil), ("claude: not found", nil),
      ("2.1.358-beta (Claude Code)", nil), ("Update 2.1.360 is there", nil),
    ] as [(String, String?)])
  func theInstalledVersionIsTheFirstWord(_ output: String, _ version: String?) {
    #expect(ClaudePlanVersionsClient.version(in: output) == version)
  }
}
