import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

/// What becomes of the file between the card and the tap, on real files.
nonisolated struct ChangedMeanwhile: CustomTestStringConvertible, Sendable {
  var testDescription: String
  var isNew = false
  var happens: @Sendable (ClaudeChangeSample) throws -> Void

  init(_ description: String, isNew: Bool = false, _ happens: @escaping @Sendable (ClaudeChangeSample) throws -> Void) {
    (testDescription, self.isNew, self.happens) = (description, isNew, happens)
  }

  private static func replaceByARename(_ sample: ClaudeChangeSample, _ text: String) throws {
    let other = sample.folder + "/other.txt"
    try Data(text.utf8).write(to: URL(filePath: other))
    try #require(rename(other, sample.path) == 0)
  }

  private static func times(of path: String) throws -> Darwin.stat {
    var info = Darwin.stat()
    try #require(lstat(path, &info) == 0)
    return info
  }

  private static func writeKeepingSizeAndTime(_ sample: ClaudeChangeSample, _ text: String) throws {
    let before = try times(of: sample.path)
    let file = open(sample.path, O_WRONLY)
    try #require(file >= 0)
    defer { close(file) }
    let bytes = Array(text.utf8)
    try #require(pwrite(file, bytes, bytes.count, 0) == bytes.count)
    try #require(futimens(file, [before.st_atimespec, before.st_mtimespec]) == 0)
    let after = try times(of: sample.path)
    try #require(after.st_size == before.st_size && after.st_ino == before.st_ino)
    try #require(after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec)
    try #require(after.st_mtimespec.tv_nsec == before.st_mtimespec.tv_nsec)
  }

  private static func swapFolder(_ sample: ClaudeChangeSample, forALinkTo target: String) throws {
    try FileManager.default.moveItem(atPath: sample.folder, toPath: target)
    try FileManager.default.createSymbolicLink(atPath: sample.folder, withDestinationPath: target)
  }

  static func guarded(_ sample: ClaudeChangeSample) -> String { sample.made.home + "/Documents" }

  static let intoAGuardedFolder = [false, true].map { isNew in
    Self("a folder above became a link into a guarded folder" + (isNew ? ", new file" : ""), isNew: isNew) {
      try $0.made.scratch.makeDirectory("home/Documents")
      try swapFolder($0, forALinkTo: guarded($0) + "/src")
    }
  }

  static let intoALinkedProject = [false, true].map { isNew in
    Self("the project became a link to where it was moved" + (isNew ? ", new file" : ""), isNew: isNew) {
      let moved = $0.made.home + "/elsewhere"
      try FileManager.default.moveItem(atPath: $0.made.project, toPath: moved)
      try FileManager.default.createSymbolicLink(atPath: $0.made.project, withDestinationPath: moved)
    }
  }

  static let dropped: [Self] =
    [
      Self("replaced by a rename") { try replaceByARename($0, "one\ntwo\nmore\n") },
      Self("other bytes, the same size and time") { try writeKeepingSizeAndTime($0, "ONE\ntwo\n") },
      Self("removed") { try FileManager.default.removeItem(atPath: $0.path) },
      Self("another place for the old text") { try $0.put("zero\none\ntwo\n") },
      Self("a second name") { try FileManager.default.linkItem(atPath: $0.path, toPath: $0.folder + "/second.txt") },
      Self("no longer readable") { try #require(chmod($0.path, 0) == 0) },
      Self("the file became a link") {
        let other = $0.folder + "/other.txt"
        try FileManager.default.moveItem(atPath: $0.path, toPath: other)
        try FileManager.default.createSymbolicLink(atPath: $0.path, withDestinationPath: other)
      },
      Self("a folder above became a link") { try swapFolder($0, forALinkTo: $0.made.project + "/moved") },
      Self("the name was taken", isNew: true) { try $0.put("") },
      Self("the name was taken by a link that leads nowhere", isNew: true) {
        try FileManager.default.createSymbolicLink(atPath: $0.path, withDestinationPath: "/nowhere")
      },
      Self("the name was taken by a folder", isNew: true) {
        try FileManager.default.createDirectory(atPath: $0.path, withIntermediateDirectories: false)
      },
      Self("the folder is gone", isNew: true) { try FileManager.default.removeItem(atPath: $0.folder) },
      Self("the folder became a link", isNew: true) { try swapFolder($0, forALinkTo: $0.made.project + "/moved") },
    ] + intoAGuardedFolder + intoALinkedProject

  static let same: [Self] = [
    Self("nothing") { _ in },
    Self("nothing, new file", isNew: true) { _ in },
    Self("changed and changed back") {
      try $0.put("else")
      try $0.put(ClaudeChangeSample.text)
    },
    Self("made again with the same bytes") {
      try FileManager.default.removeItem(atPath: $0.path)
      try $0.put(ClaudeChangeSample.text)
    },
    Self("replaced by a rename with the same bytes") { try replaceByARename($0, ClaudeChangeSample.text) },
    Self("the name taken and free again", isNew: true) {
      try $0.put("else")
      try FileManager.default.removeItem(atPath: $0.path)
    },
  ]
}

@MainActor
struct ClaudeChangeLastLookTests {
  private static let tab = ClaudeQuestionSamples.tab

  private static func requests() -> ClaudeRequests {
    ClaudeRequests(isOn: { false }, allowsChanges: { true })
  }

  private static func allow(_ request: UUID) -> ClaudeRequestAnswer {
    ClaudeRequestAnswer(request: request, tap: UUID(), decision: .allow)
  }

  @Test(arguments: ChangedMeanwhile.dropped)
  func anAllowanceForAnotherFileIsDropped(_ meanwhile: ChangedMeanwhile) throws {
    let sample = try ClaudeChangeSample(isNew: meanwhile.isNew)
    defer { sample.remove() }
    let requests = Self.requests()
    let hook = FakeHookConnection()
    let id = try requests.ask(sample, from: hook)
    try meanwhile.happens(sample)
    let allow = Self.allow(id)
    #expect(requests.answer(allow, tab: Self.tab) == .changed)
    #expect(hook.answers.isEmpty && hook.wasClosed)
    #expect(requests.list(tab: Self.tab, withCommands: true, withChanges: true).isEmpty)
    #expect(requests.answer(allow, tab: Self.tab) == .changed)
    #expect(requests.answer(Self.allow(id), tab: Self.tab) == .closed)
    #expect(hook.answers.isEmpty)
  }

  @Test(arguments: ChangedMeanwhile.same)
  func anAllowanceForTheSameFileIsHandedOver(_ meanwhile: ChangedMeanwhile) throws {
    let sample = try ClaudeChangeSample(isNew: meanwhile.isNew)
    defer { sample.remove() }
    let requests = Self.requests()
    let hook = FakeHookConnection()
    let id = try requests.ask(sample, from: hook)
    #expect(
      requests.list(tab: Self.tab, withCommands: true, withChanges: true)
        == [ClaudeRequest(id: id, change: sample.change)])
    try meanwhile.happens(sample)
    let allow = Self.allow(id)
    #expect(requests.answer(allow, tab: Self.tab) == .sent)
    #expect(hook.answers == [allow])
    try sample.put("else")
    #expect(requests.answer(allow, tab: Self.tab) == .sent)
    #expect(requests.answer(Self.allow(id), tab: Self.tab) == .other)
    #expect(hook.answers == [allow])
  }

  @Test(arguments: ChangedMeanwhile.dropped)
  func aRefusalGoesThroughWhateverBecameOfTheFile(_ meanwhile: ChangedMeanwhile) throws {
    let sample = try ClaudeChangeSample(isNew: meanwhile.isNew)
    defer { sample.remove() }
    let requests = Self.requests()
    let hook = FakeHookConnection()
    let id = try requests.ask(sample, from: hook)
    try meanwhile.happens(sample)
    let deny = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .deny(words: "Not that one."))
    sample.asked.setValue([])
    #expect(requests.answer(deny, tab: Self.tab) == .sent)
    #expect(hook.answers == [deny])
    #expect(sample.asked.value.isEmpty, "a refusal looks at nothing")
  }

  @Test func aDropIsTheEndOfTheRequest() throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let requests = Self.requests()
    let hook = FakeHookConnection()
    let id = try requests.ask(sample, from: hook)
    try sample.put("else")
    let allow = Self.allow(id)
    #expect(requests.answer(allow, tab: Self.tab) == .changed)
    try sample.put(ClaudeChangeSample.text)
    #expect(requests.answer(allow, tab: Self.tab) == .changed)
    let deny = ClaudeRequestAnswer(request: id, tap: UUID(), decision: .deny())
    #expect(requests.answer(deny, tab: Self.tab) == .closed)
    #expect(!requests.ask(id: id, tab: Self.tab, change: try sample.access(), from: hook.connection))
    #expect(hook.answers.isEmpty)
  }

  @Test(arguments: ChangedMeanwhile.intoAGuardedFolder)
  func theLastLookAsksNothingAtAGuardedPlace(_ meanwhile: ChangedMeanwhile) throws {
    let sample = try ClaudeChangeSample(isNew: meanwhile.isNew)
    defer { sample.remove() }
    let requests = Self.requests()
    let id = try requests.ask(sample, from: FakeHookConnection())
    try meanwhile.happens(sample)
    sample.asked.setValue([])
    #expect(requests.answer(Self.allow(id), tab: Self.tab) == .changed)
    let asked = sample.asked.value
    #expect(asked.contains(sample.folder), "it looked")
    #expect(!asked.contains { DeviceOpenFile.contains($0, in: ChangedMeanwhile.guarded(sample)) }, "\(asked)")
  }

  /// The model's guard "looksLast", without a clock: whoever still works a change out for the tap finds the file
  /// changed when they are done.
  @Test(arguments: [false, true]) func nothingIsWorkedOutBeforeTheHandOver(_ isNew: Bool) throws {
    let sample = try ClaudeChangeSample(isNew: isNew)
    defer { sample.remove() }
    let isShown = LockIsolated(false)
    let look = try ClaudeChangeLastLook(sample.message, sample.reader) { reading throws(ClaudeFileChange.Silence) in
      let change = try ClaudeFileChangeReader.change(from: reading)
      if isShown.value { try? sample.put("somebody else's\ntwo\n") }
      return change
    }
    isShown.setValue(true)
    let onTheDisk: @Sendable () -> Data? = { try? Data(contentsOf: URL(filePath: sample.path)) }
    let shown = onTheDisk()
    var handedOver: [Data?] = []
    let hook = ClaudeHookConnection(isThere: { true }, answer: { _ in handedOver.append(onTheDisk()) }, close: {})
    let requests = Self.requests()
    let id = UUID()
    let access = ClaudeChangeAccess(change: look.change, isAsShown: look.isAsShown)
    try #require(requests.ask(id: id, tab: Self.tab, change: access, from: hook))
    #expect(requests.answer(Self.allow(id), tab: Self.tab) == .sent)
    #expect(handedOver == [shown], "the file at the hand-over is the one on the card")
  }

  @Test func aLineFarFromTheChangeCounts() throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let lines = (1...40).map { "line \($0)" }.joined(separator: "\n") + "\n"
    try sample.put(lines)
    let message = try JSONSerialization.data(
      withJSONObject: ClaudeChangeProject.message(
        "Edit", ["file_path": sample.path, "old_string": "line 2\n", "new_string": "LINE 2\n"]))
    let access = try sample.read(message, sample.made.project).get()
    #expect(access.isAsShown())
    try sample.put(lines.replacing("line 30", with: "LINE 30"))
    #expect(!access.isAsShown())
    try sample.put(lines)
    #expect(access.isAsShown())
  }

  /// Claude writes to the path in its message, wherever that leads by then.
  @Test func theLastLookGoesWhereClaudeWrites() throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let link = sample.made.home + "/link"
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: sample.folder)
    let message = try JSONSerialization.data(
      withJSONObject: ClaudeChangeProject.message(
        "Edit", ["file_path": link + "/a.txt", "old_string": "two", "new_string": "three"]))
    let access = try sample.read(message, link).get()
    #expect(access.change.place == sample.path && access.isAsShown())
    try FileManager.default.removeItem(atPath: link)
    try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: sample.made.project)
    #expect(!access.isAsShown())
  }

  private static func source(_ name: String) throws -> String {
    try String(contentsOf: KageSources.root.appending(path: name), encoding: .utf8)
  }

  private static func functions(of name: String, with words: String...) throws -> [String] {
    try source(name).components(separatedBy: "\n  }\n").filter { function in words.contains(where: function.contains) }
  }

  private static func expectOneStep(_ function: String) {
    for word in ["async", "await", "Task", "DispatchQueue", "asyncAfter", ".sink", "MainActor.run", "Effect"] {
      #expect(!function.contains(word), "\(word)")
    }
  }

  /// The model's guard "looksLast": the look reads and compares, and that is all.
  @Test func theLastLookOnlyReadsAndCompares() throws {
    let looks = try Self.functions(of: "supacode/DeviceGate/ClaudeChangeLastLook.swift", with: "func isAsShown(")
    let look = try #require(looks.first?.components(separatedBy: "func isAsShown(").last)
    #expect(looks.count == 1)
    #expect(look.contains("reader.find("))
    #expect(
      look.matches(of: /[A-Za-z.]+\(/).map { String($0.output) } == ["reader.find(", ".elementsEqual("], "\(look)")
    Self.expectOneStep(look)
    let finds = try Self.functions(of: "supacode/DeviceGate/ClaudeFileChangeReader.swift", with: "func find(")
    let find = try #require(finds.first?.components(separatedBy: "func find(").last)
    #expect(finds.count == 1)
    for word in ["ClaudeFileChange(", "ClaudeFileCall(", "change(", "newText", "places"] {
      #expect(!find.contains(word), "\(word)")
    }
    Self.expectOneStep(find)
    let access = try Self.source("supacode/Features/DeviceAccess/ClaudeChangeAccess.swift")
    #expect(access.contains("Self(change: look.change, isAsShown: look.isAsShown)"), "handed on as it is")
    #expect(access.components(separatedBy: "isAsShown").count == 4, "declared, and handed on once")
  }

  /// The model's guard "inOneStep": an await between the look and the hand-over gives the file time to change.
  @Test func theLookAndTheHandOverAreOneStep() throws {
    let look = "isAsShown()"
    let handOver = "hook.answer("
    let functions = try Self.functions(
      of: "supacode/Features/ClaudeRequests/ClaudeRequests.swift", with: look, handOver)
    let function = try #require(functions.first)
    #expect(functions.count == 1, "one function has them both, and no other has either")
    let lookPlace = try #require(function.range(of: look))
    let handOverPlace = try #require(function.range(of: handOver))
    try #require(lookPlace.upperBound < handOverPlace.lowerBound)
    #expect(
      function[lookPlace.upperBound..<handOverPlace.lowerBound].split(whereSeparator: \.isWhitespace)
        == ["{", "request.hook.close()", "return", ".changed", "}", "request."], "nothing else between the two")
    #expect(function.components(separatedBy: look).count == 2 && function.components(separatedBy: handOver).count == 2)
    #expect(function.contains("func handOver("))
    Self.expectOneStep(function)
  }

  /// With this Mac's own calls instead of a made-up home, in a folder of ours that no guard is about.
  @Test func aProjectBelowUsersOnThisMacGivesAChange() throws {
    let project = KageSources.root.appending(path: ".build/live-change-\(UUID().uuidString.prefix(8))")
    let file = project.appending(path: "src/a.txt")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: project) }
    try Data(ClaudeChangeSample.text.utf8).write(to: file)
    let path = file.path(percentEncoded: false)
    try #require(path.hasPrefix("/Users/"))
    let message = try JSONSerialization.data(
      withJSONObject: ClaudeChangeProject.message("Edit", ["file_path": path, "old_string": "two", "new_string": "3"]))
    let access = try ClaudeChangeAccess.live(message, project.path(percentEncoded: false)).get()
    #expect(access.change.place == path)
    #expect(access.change.hunks == [[.stays(before: 1, after: 1, "one"), .goes(2, "two"), .comes(2, "3")]])
    #expect(access.isAsShown())
    try Data("else\n".utf8).write(to: file)
    #expect(!access.isAsShown())
  }

  @Test func equalMeansEqualBytes() throws {
    let sample = try ClaudeChangeSample()
    defer { sample.remove() }
    let change = sample.change
    func with(_ alter: (inout ClaudeChange) -> Void) -> ClaudeChange {
      var other = change
      alter(&other)
      return other
    }
    #expect(change == with { _ in })
    let (one, two) = ("caf\u{E9}", "cafe\u{301}")
    #expect(one == two)
    #expect(with { $0.place = one } != with { $0.place = two })
    for row in [ClaudeChange.Row.goes, ClaudeChange.Row.comes] {
      #expect(with { $0.hunks = [[row(1, one)]] } != with { $0.hunks = [[row(1, two)]] })
    }
    #expect(ClaudeChange.Row.stays(before: 1, after: 1, one) != .stays(before: 1, after: 1, two))
    #expect(ClaudeChange.Row.goes(1, one) != .comes(1, one))
    let others = [
      with { $0.place = "/other" }, with { $0.kind = .overwritten }, with { $0.places = 2 },
      with { $0.lineCount.after = 3 }, with { $0.lacksLastLineEnd.after = true }, with { $0.hunks = [] },
      with { $0.stays = [] }, with { $0.blankDifferences = [.init(goes: 2, comes: 2)] },
    ]
    #expect(others.allSatisfy { $0 != change })
    #expect(others.count == Mirror(reflecting: change).children.count)
  }
}
