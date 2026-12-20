import ConcurrencyExtras
import Darwin
import Foundation
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct DeviceNamedVideoTests {
  @Test func aVideoIsReadPieceByPieceEachWithItsPlaceAndOfOneVersion() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let video = NamedFilesSetup.bytes((5 << 20) / 2)
    let path = try setup.makeVideo("work/clip.mov", video)
    try setup.names(path)
    let first = try #require(try setup.piece(path, maxBytes: 10).piece)
    #expect(first.data == video.prefix(10) && first.offset == 0 && first.size == Int64(video.count))
    var arrived = Data()
    while arrived.count < video.count {
      let answer = try setup.piece(path, from: Int64(arrived.count), of: first.version)
      let piece = try #require(answer.piece, "\(String(describing: answer.error))")
      #expect(answer.isAllowed && piece.offset == Int64(arrived.count) && piece.size == first.size)
      #expect(piece.version == first.version)
      try #require(!piece.data.isEmpty)
      arrived += piece.data
    }
    #expect(arrived == video)
    try setup.names(setup.work)
    #expect(try setup.piece(setup.work, below: "clip.mov", from: 7, maxBytes: 3).piece?.data == video[7..<10])
  }

  @Test func aPieceIsNeverLargerThanOneMegabyteAndLiesInTheFile() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let path = try setup.makeVideo("work/clip.mp4", NamedFilesSetup.bytes(3 << 20))
    try setup.names(path)
    for largest in [.max, 2 << 20, (1 << 20) + 1, 1 << 20] as [Int64] {
      #expect(try setup.piece(path, from: 5, maxBytes: largest).piece?.data.count == 1 << 20, "\(largest)")
    }
    #expect(try setup.piece(path, from: (3 << 20) - 4).piece?.data.count == 4)
    for (offset, largest) in [(-1, 5), (.min, 5), (3 << 20, 5), (.max, 5), (0, 0), (0, -5)] as [(Int64, Int64)] {
      let answer = try setup.piece(path, from: offset, maxBytes: largest)
      #expect(answer.piece == nil && answer.error?.code == .badRequest && !answer.isAllowed, "\(offset) \(largest)")
    }
  }

  @Test func aPieceOpensExactlyWhereLookingAtTheSameFileIsAllowed() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let names = [
      "work/a.mov", "project/a.mov", "Library/a.mov", ".ssh/a.mov", ".claude/projects/-a/a.mov", ".hidden/a.mov",
      ".kage/repos/app/fix/a.mov", ".kage/a.mov", "work/.git/a.mov", "work/credentials.mov", "work/secret.mov",
      "project/credentials.mov",
    ]
    for name in names { _ = try setup.makeVideo(name, Data("SECRET".utf8)) }
    _ = try setup.makeVideo("work/key.mov", Data("-----BEGIN OPENSSH PRIVATE KEY-----".utf8))
    try setup.disk.link("home/work/link.mov", to: setup.home + "/Library/a.mov")
    try setup.disk.link("home/work/good.mov", to: "a.mov")
    try setup.disk.link("home/work/lost.mov", to: "none.mov")
    let paths = (names + ["work/key.mov", "work/link.mov", "work/good.mov", "work/lost.mov", "work/none.mov"])
      .map { setup.home + "/" + $0 }
    var opened: [String] = []
    for path in paths {
      for (named, below) in [(path, nil), (setup.home, String(path.dropFirst(setup.home.count + 1)))]
        as [(String, String?)]
      {
        try setup.names(named)
        let looked = try setup.stat(named, below: below)
        let piece = try setup.piece(named, below: below)
        #expect(piece.error == looked.error, "\(path) \(below ?? "")")
        #expect((piece.piece != nil) == (looked.kind != nil), "\(path) \(below ?? "")")
        #expect(piece.isAllowed == (piece.piece != nil), "\(path) \(below ?? "")")
        if piece.piece != nil { opened.append(String(path.dropFirst(setup.home.count + 1))) }
      }
    }
    #expect(
      opened.sorted() == [
        ".kage/repos/app/fix/a.mov", "project/a.mov", "project/credentials.mov", "work/a.mov", "work/good.mov",
      ])
  }

  @Test func onlyWhatThatMessageOfThisConversationNamesIsPlayed() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let named = try setup.makeVideo("work/a.mov", Data("a".utf8))
    let other = try setup.makeVideo("work/b.mov", Data("SECRET".utf8))
    try setup.names(other)
    try setup.conversation.append(ClaudeRow.user("`\(other)`"))
    try setup.names(named)
    #expect(try setup.piece(named).piece?.data == Data("a".utf8))
    #expect(try setup.piece(other).error == DeviceNamedFiles.notNamed)
    var asked = try setup.file(named)
    asked.conversation = FakeClaude.second
    let elsewhere = NamedAnswer(
      try setup.files().answer(.piece(id: 1, asked, from: 0, maxBytes: 5, of: nil)))
    #expect(elsewhere.error == DeviceNamedFiles.otherConversation && !elsewhere.isAllowed)
    let nothing = DeviceNamedFilesRequest(id: 1, operation: .read)
    var blank = nothing
    (blank.offset, blank.maxBytes) = (0, 5)
    #expect(NamedAnswer(try setup.files().answer(blank)).error == DeviceNamedFiles.notNamed)
  }

  @Test(arguments: ["work/a.mkv", "work/a.txt", "work/a", "work/mov", "project/a.swift", "work/a.mov.zip"])
  func noOtherKindOfFileIsReadInPieces(_ name: String) throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let path = try setup.makeVideo(name, Data("text".utf8))
    try setup.disk.link("home/work/looks-like-one.mov", to: path)
    for asked in [path, setup.work + "/looks-like-one.mov"] {
      try setup.names(asked)
      #expect(try setup.read(asked).text == "text")
      let answer = try setup.piece(asked)
      #expect(answer.piece == nil && answer.error == DeviceNamedFiles.noVideo && !answer.isAllowed)
    }
    try setup.names(setup.work)
    #expect(try setup.piece(setup.work).error == DeviceNamedFiles.noVideo)
  }

  @Test func aVideoOverFiveHundredMegabytesIsNotReadAtAll() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let largest = Int64(500 << 20)
    let fits = try setup.makeHollowVideo("work/fits.MOV", size: largest)
    try setup.names(fits)
    #expect(try setup.piece(fits, from: largest - 3).piece?.data == Data(count: 3))
    let large = try setup.makeHollowVideo("work/large.m4v", size: largest + 1)
    try setup.names(large)
    let answer = try setup.piece(large)
    #expect(answer.error?.code == .tooLarge && answer.error?.size == largest + 1 && !answer.isAllowed)
    #expect(try setup.piece(large, from: 5).piece == nil)
  }

  @Test(arguments: ["grown", "cut", "rewritten", "replaced", "replaced by its copy"])
  func aFileThatChangedIsNotPlayedOn(_ change: String) throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let video = NamedFilesSetup.bytes(1000)
    let path = try setup.makeVideo("work/clip.mov", video)
    try setup.names(path)
    let version = try #require(try setup.piece(path, maxBytes: 100).piece).version
    #expect(try setup.piece(path, from: 100, of: version).piece?.data == video[100...])
    var info = Darwin.stat()
    try #require(stat(path, &info) == 0)
    let handle = try FileHandle(forUpdating: URL(filePath: path))
    defer { try? handle.close() }
    switch change {
    case "grown":
      try handle.seekToEnd()
      try handle.write(contentsOf: Data("more".utf8))
    case "cut": try handle.truncate(atOffset: 900)
    case "rewritten": try handle.write(contentsOf: Data("other".utf8))
    default:
      let next = try setup.makeVideo(
        "work/next.mov", change == "replaced" ? NamedFilesSetup.bytes(1000, seed: 2) : video)
      try #require(rename(next, path) == 0)
    }
    var times = [info.st_atimespec, info.st_mtimespec]
    try #require(utimensat(AT_FDCWD, path, &times, 0) == 0)
    for offset in [Int64(0), 100] {
      let answer = try setup.piece(path, from: offset, of: version)
      #expect(answer.piece == nil && answer.error == .fileChanged && !answer.isAllowed, "\(change)")
    }
    let again = try #require(try setup.piece(path).piece)
    #expect(again.version != version)
    #expect(try setup.piece(path, from: 5, of: again.version).piece != nil)
  }

  @Test func aVideoThatIsGoneSaysSo() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let path = try setup.makeVideo("work/clip.mov", NamedFilesSetup.bytes(100))
    try setup.names(path)
    let version = try #require(try setup.piece(path).piece).version
    try FileManager.default.removeItem(atPath: path)
    let answer = try setup.piece(path, from: 5, of: version)
    #expect(answer.error?.code == .notFound && answer.piece == nil)
  }

  @Test func aPieceChangesNothing() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let video = NamedFilesSetup.bytes(100)
    let path = try setup.makeVideo("work/clip.mov", video)
    try setup.names(path)
    let version = try #require(try setup.piece(path).piece).version
    for operation in [RemoteFileOperation.write, .watch, .gitStatus] {
      var request = DeviceNamedFilesRequest(id: 4, operation, try setup.file(path))
      (request.offset, request.maxBytes) = (0, 10)
      let answer = NamedAnswer(try setup.files().answer(request))
      #expect(answer.error == DeviceGateFiles.notAllowed && !answer.isAllowed)
    }
    #expect(FileManager.default.contents(atPath: path) == video)
    #expect(try setup.piece(path).piece?.version == version)
  }
}

extension DeviceNamedVideoTests {
  /// A file that is written while it is read: the bytes are always those of the version they are said to be of.
  @Test(.timeLimit(.minutes(1)))
  func aPieceReadWhileTheFileIsWrittenIsOfTheVersionItSays() throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    let size = 1 << 20
    let path = try setup.makeVideo("work/clip.mov", Data(repeating: 0, count: size))
    try setup.names(path)
    let files = try setup.files()
    let asked = try setup.file(path)
    let written = LockIsolated<[String: UInt8]>([:])
    let isOver = LockIsolated(false)
    let writer = DispatchGroup()
    DispatchQueue.global().async(group: writer) {
      let descriptor = open(path, O_WRONLY | O_CLOEXEC)
      defer { close(descriptor) }
      var value: UInt8 = 0
      while !isOver.value {
        value = value % 250 + 1
        _ = [UInt8](repeating: value, count: size).withUnsafeBytes { pwrite(descriptor, $0.baseAddress, $0.count, 0) }
        guard let version = try? DeviceOpenFile(path).version().text else { continue }
        written.withValue { [value] in $0[version] = value }
        usleep(300)
      }
    }
    var pieces: [DeviceVideoPiece] = []
    var tries = 0
    let end = ContinuousClock.now + .seconds(40)
    while tries < 1500 || (pieces.count < 100 && .now < end) {
      tries += 1
      if let piece = NamedAnswer(files.answer(.piece(id: 1, asked, from: 0, maxBytes: .max, of: nil))).piece {
        pieces.append(piece)
      }
    }
    isOver.setValue(true)
    writer.wait()
    var checked = 0
    for piece in pieces {
      guard let value = written.value[piece.version] else { continue }
      checked += 1
      #expect(piece.data.allSatisfy { $0 == value }, "not what was written in \(piece.version)")
    }
    #expect(checked > 50, "\(checked) of \(pieces.count)")
  }

  /// The way of the verifier of ios-named-files: a name that leads to an open file and to a closed one by turns.
  @Test(.timeLimit(.minutes(1)), arguments: ["link", "folder"])
  func aNameThatIsSwappedWhileItIsReadNeverGivesAByteOfAClosedFile(_ swapped: String) throws {
    let setup = try NamedFilesSetup()
    defer { setup.remove() }
    _ = try setup.makeVideo("good/clip.mov", Data("good".utf8))
    _ = try setup.makeVideo(".ssh/clip.mov", Data("SECRET".utf8))
    _ = try setup.disk.scratch.makeDirectory("home/parked")
    let isLink = swapped == "link"
    let (here, parked) = isLink ? ("work/clip.mov", "parked/clip.mov") : ("work/out", "parked/out")
    try setup.disk.link("home/" + here, to: setup.home + (isLink ? "/good/clip.mov" : "/good"))
    try setup.disk.link("home/" + parked, to: setup.home + (isLink ? "/.ssh/clip.mov" : "/.ssh"))
    let path = setup.home + (isLink ? "/work/clip.mov" : "/work/out/clip.mov")
    try setup.names(path)
    let files = try setup.files()
    let asked = try setup.file(path)
    let isOver = LockIsolated(false)
    let swapper = DispatchGroup()
    let (first, second) = (setup.home + "/" + here, setup.home + "/" + parked)
    DispatchQueue.global().async(group: swapper) {
      while !isOver.value { renamex_np(first, second, UInt32(RENAME_SWAP)) }
    }
    var answers: [String: Int] = [:]
    for _ in 0..<4000 {
      let answer = NamedAnswer(files.answer(.piece(id: 1, asked, from: 0, maxBytes: 100, of: nil)))
      let text = answer.piece.map { String(bytes: $0.data, encoding: .utf8) ?? "?" }
      answers[text ?? answer.error?.message ?? "?", default: 0] += 1
    }
    isOver.setValue(true)
    swapper.wait()
    #expect(Set(answers.keys) == ["good", DeviceNamedFiles.closed.message], "\(answers)")
  }
}

extension DeviceNamedVideoTests {
  private struct Playing {
    let host: DeviceGateHost
    let claude: FakeClaude
    let named: DeviceGateStream
    let video: DeviceNamedFile
  }

  /// A video Claude names, in a channel of the real gate.
  private func playing(_ name: String = "made/clip.mov") async throws -> Playing {
    let host = try DeviceGateHost()
    let device = try host.addDevice()
    let path = try host.makeFile(name, "VIDEO-SECRET")
    let claude = try await FakeClaude.start(in: host)
    try claude.isIn(FakeClaude.first)
    try claude.write(ClaudeRow.says("`\(path)`"), to: FakeClaude.first)
    host.lists(claude.pid)
    let chat = try host.chat(device)
    defer { chat.stop() }
    #expect(await chat.waits(for: "}\n"))
    let conversation = try #require(chat.frames.first?.page?.conversation)
    let named = try host.named(device)
    let video = DeviceNamedFile(conversation: conversation, entry: claude.lastEntry(), path: path)
    return Playing(host: host, claude: claude, named: named, video: video)
  }

  @Test(.timeLimit(.minutes(2)))
  func theClosedPlacesAreLookedUpForEveryPiece() async throws {
    let playing = try await playing("second-account/clip.mov")
    let (host, named, video) = (playing.host, playing.named, playing.video)
    defer {
      named.stop()
      host.shutdown()
    }
    let first = try #require(try await named.piece(video, maxBytes: 5)?.piece)
    #expect(first.data == Data("VIDEO".utf8))
    #expect(try await named.piece(video, from: 5, maxBytes: 1, of: first.version)?.piece?.data == Data("-".utf8))
    let other = try await FakeClaude.start(
      in: host, session: DeviceGateHost.stoppedSession,
      folder: host.root.appending(path: "second-account", directoryHint: .isDirectory))
    defer { other.end() }
    let answer = try await named.piece(video, from: 6, of: first.version)
    #expect(answer?.piece == nil && answer?.error == DeviceNamedFiles.closed)
  }

  @Test(.timeLimit(.minutes(2)))
  func thePlayingIsLoggedOnceAndEveryRefusalEachTime() async throws {
    let playing = try await playing()
    let (host, named, video) = (playing.host, playing.named, playing.video)
    defer {
      named.stop()
      host.shutdown()
    }
    let version = try #require(try await named.piece(video, maxBytes: 5)?.piece).version
    for offset in 5..<10 { #expect(try await named.piece(video, from: Int64(offset), of: version)?.piece != nil) }
    let actions = try host.logEntries().filter { $0.event == .action && $0.action == "named read" }
    #expect(actions.map(\.target) == [video.path])

    let changed = try #require(FileHandle(forWritingAtPath: video.path))
    try changed.write(contentsOf: Data("OTHER".utf8))
    try changed.close()
    for _ in 0..<2 { #expect(try await named.piece(video, from: 5, of: version)?.error == .fileChanged) }
    #expect(try await named.piece(video, from: 5000)?.error?.code == .badRequest)
    try playing.claude.write(ClaudeRow.user("after a clear"), to: FakeClaude.second)
    try playing.claude.isIn(FakeClaude.second)
    #expect(try await named.piece(video, from: 5, of: version)?.error == DeviceNamedFiles.otherConversation)
    try playing.claude.isIn(FakeClaude.first)
    #expect(try await named.piece(video, maxBytes: 5)?.piece?.data == Data("OTHER".utf8))
    playing.claude.end()
    #expect(try await host.eventually { ProcessIdentity.of(playing.claude.pid) == nil })
    let ended = try await named.piece(video, from: 5)
    #expect(ended?.error?.message == DeviceGateRefusal.unknownTarget.message && ended?.piece == nil)
    let refusals = try host.logEntries().filter { $0.event == .refused }
    #expect(refusals.count == 5 && refusals.allSatisfy { $0.action == "named read" }, "\(refusals)")
    #expect(!(try host.logText()).contains("SECRET"))
  }

  @Test(.timeLimit(.minutes(2)), arguments: ["removed", "unreadable"])
  func aVideoThatCantBeReadAnyMoreIsARefusalInTheLog(_ what: String) async throws {
    let playing = try await playing()
    let (host, named, video) = (playing.host, playing.named, playing.video)
    defer {
      named.stop()
      host.shutdown()
    }
    let version = try #require(try await named.piece(video, maxBytes: 5)?.piece).version
    if what == "removed" {
      try FileManager.default.removeItem(atPath: video.path)
    } else {
      try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: video.path)
    }
    for _ in 0..<2 {
      let answer = try await named.piece(video, from: 5, of: version)
      #expect(answer?.piece == nil && answer?.error != nil)
    }
    let refusals = try host.logEntries().filter { $0.event == .refused }
    #expect(refusals.map(\.action) == ["named read", "named read"])
  }
}
