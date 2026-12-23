import Darwin
import Foundation
import Testing

@testable import supacode

nonisolated struct ClaudeGuardedPlaceTests {
  @Test(arguments: [
    "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "documents", "DESKTOP",
    "De\u{17F}ktop", "Des\u{212A}top", "Document\u{17F}",
  ])
  func aProjectInAGuardedFolderOfAHome(_ name: String) throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let guarded = disk.home + "/" + name
    let project = try disk.project("home/\(name)/app")
    for file in ["a.txt", "new.txt"] {
      #expect(try disk.write(project + "/" + file, in: project) == .guardedPlace, "\(file)")
    }
    #expect(try disk.write(guarded + "/a.txt", in: guarded) == .guardedPlace)
    #expect(disk.asked(at: guarded) == [])
    #expect(disk.asked(at: disk.home) != [])
  }

  @Test func ordinaryFoldersGiveAChange() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    for name in ["Developer/app", "Documents2", "My Documents", "Public/app", "Desktop.old", ".kage/repos/app"] {
      let project = try disk.project("home/" + name)
      #expect(try disk.write(project + "/a.txt", in: project) == nil, "\(name)")
      #expect(try disk.write(project + "/new.txt", in: project) == nil, "\(name)")
    }
    let project = try disk.project("home/app")
    let inside = try disk.scratch.makeFile("home/app/Documents/a.txt", contents: "one\n")
    #expect(try disk.write(inside, in: project) == nil)
    let beside = try disk.project("Documents")
    #expect(try disk.write(beside + "/a.txt", in: beside) == nil)
  }

  @Test func everyFolderInUsersIsAHome() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    disk.isWhollyMadeUp = true
    (disk.users, disk.account) = ("/Users", "/Users/made-up-person")
    let places = try #require(disk.places())
    for home in [
      "/Users/made-up-person", "/users/another-one", "/U\u{17F}ers/made-up-person", "/Users/nobody/../another-one",
      "/System/Volumes/Data/Users/made-up-person", "/system/volumes/DATA/users/another-one",
    ] {
      #expect(places.place(of: home + "/Pictures/app/a.txt") == nil, "\(home)")
      #expect(places.place(of: home + "/Pictures") == nil, "\(home)")
      #expect(places.place(of: home + "/Developer/app/a.txt") != nil, "\(home)")
    }
    #expect(places.place(of: "/Users/Shared/app/Pictures/a.txt") == "/Users/Shared/app/Pictures/a.txt")
    #expect(!disk.record.contains { $0.contains("Pictures") && !$0.contains("Shared") })
  }

  @Test func aHomeNamedThroughTheDataVolume() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let data = "/System/Volumes/Data"
    let guarded = try disk.project("home/Documents/app")
    let ordinary = try disk.project("home/app")
    for account in [data + disk.home, disk.home, disk.home + "/"] {
      disk.account = account
      #expect(try disk.write(guarded + "/a.txt", in: guarded) == .guardedPlace)
      #expect(try disk.write(data + guarded + "/a.txt", in: data + guarded) == .guardedPlace)
      #expect(try disk.write(ordinary + "/a.txt", in: ordinary) == nil)
    }
    #expect(disk.asked(at: disk.home + "/Documents") == [])
    #expect(disk.asked(at: data + disk.home + "/Documents") == [])
  }

  /// Everywhere else Kage can't know which folders macOS guards.
  @Test func onlyAMacWhoseHomeIsAPlainFolderDirectlyInUsersGivesAChange() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    try disk.project("home/Documents/app")
    try disk.project("home/deeper")
    try disk.scratch.makeFile("a-file", contents: "one\n")
    try disk.scratch.makeDirectory("People")
    try disk.project("Others/ada/app")
    let link = disk.scratch.path + "/linked"
    try disk.link(link, to: disk.home)
    #expect(try disk.write(project + "/a.txt", in: project) == nil)
    let homes: [(String?, String)] = [
      (disk.home, disk.scratch.path + "/People"), (disk.home + "/deeper", disk.scratch.path),
      (disk.scratch.path + "/Others/ada", disk.scratch.path + "/People"),
      (disk.home + "/Documents/app", disk.scratch.path), (link, disk.scratch.path), (link + "/", disk.scratch.path),
      (disk.scratch.path + "/a-file", disk.scratch.path), (disk.scratch.path + "/nobody", disk.scratch.path),
      (disk.scratch.path, disk.scratch.path), ("/", disk.scratch.path), ("", disk.scratch.path),
      ("home", disk.scratch.path), (disk.home + "/deeper/..", disk.scratch.path), (nil, disk.scratch.path),
    ]
    for (account, users) in homes {
      (disk.account, disk.users) = (account, users)
      disk.forgetWhatWasAsked()
      #expect(try disk.write(project + "/a.txt", in: project) == .guardedPlace, "\(account ?? "no home")")
      let home = account.map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
      #expect(Set(disk.record).isSubset(of: [home ?? ""]), "\(account ?? "no home"): \(disk.record)")
    }
  }

  /// The disk takes U+1C80 for U+0432, and Swift's folding doesn't.
  @Test func aHomeInAnotherSpellingOfACyrillicLetter() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    try disk.project("\u{432}ase/Documents/app")
    try disk.project("\u{432}ase/app")
    let home = disk.scratch.path + "/\u{432}ase"
    let other = disk.scratch.path + "/\u{1C80}ase"
    try #require(FileManager.default.fileExists(atPath: other + "/app/a.txt"))
    for users in [disk.scratch.path, disk.scratch.path + "/People"] {
      (disk.account, disk.users) = (home, users)
      for spelled in [home, other] {
        let project = spelled + "/Documents/app"
        #expect(try disk.write(project + "/a.txt", in: project) == .guardedPlace, "\(users)")
        #expect(disk.asked(at: spelled + "/Documents") == [], "\(users)")
      }
    }
  }

  /// Then the folders of every home lie somewhere else than where they are looked for.
  @Test func aMacWhoseUsersFolderIsALink() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let guarded = try disk.project("elsewhere/ada/Documents/app")
    let ordinary = try disk.project("elsewhere/ada/app")
    let users = disk.scratch.path + "/People"
    try disk.link(users, to: disk.scratch.path + "/elsewhere")
    (disk.account, disk.users) = (users + "/ada", users)
    for project in [guarded, ordinary, users + "/ada/app"] {
      #expect(try disk.write(project + "/a.txt", in: project) == .guardedPlace, "\(project)")
    }
    #expect(Set(disk.record).isSubset(of: [users, users + "/ada"]), "\(disk.record)")
  }

  @Test func theHomeComesFromTheUserRecord() throws {
    let record = try #require(getpwuid(getuid())?.pointee.pw_dir)
    #expect(MacGuardedPlaces.Calls.live.home() == String(cString: record))
    #expect(MacGuardedPlaces.Calls.live.users == "/Users")
    let walk = KageSources.root.appending(path: "supacode/DeviceGate/MacGuardedPlaces.swift")
    let text = try String(contentsOf: walk, encoding: .utf8)
    for token in ["NSHomeDirectory", "NSUserName", "homeDirectory", "getenv", "ProcessInfo", "environment"] {
      #expect(!text.contains(token), "\(token)")
    }
  }

  @Test func aLinkToAHome() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    try disk.project("home/Documents/app")
    try disk.project("home/app")
    let link = disk.scratch.path + "/linked"
    try disk.link(link, to: disk.home)
    #expect(try disk.write(link + "/Documents/app/a.txt", in: link + "/Documents/app") == .guardedPlace)
    #expect(try disk.write(link + "/app/a.txt", in: link + "/app") == nil)
    #expect(disk.asked(at: disk.home + "/Documents") + disk.asked(at: link + "/Documents") == [])
  }

  @Test func aLinkFromAnOrdinaryProjectIntoAGuardedFolder() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    let target = try disk.scratch.makeFile("home/Documents/notes/a.txt", contents: "one\n")
    try disk.link(project + "/whole", to: disk.home + "/Documents/notes")
    try disk.link(project + "/relative", to: "../Documents/notes")
    try disk.link(project + "/roundabout", to: "./missing/../../app/relative")
    try disk.link(project + "/again", to: "relative")
    try disk.link(project + "/a-file.txt", to: target)
    try disk.link(project + "/nowhere.txt", to: "../Documents/new.txt")
    for name in [
      "whole/a.txt", "whole/new.txt", "relative/a.txt", "again/a.txt", "a-file.txt", "nowhere.txt",
    ] {
      #expect(try disk.write(project + "/" + name, in: project) == .guardedPlace, "\(name)")
    }
    #expect(try disk.write(project + "/roundabout/a.txt", in: project) == .guardedPlace)
    #expect(disk.asked(at: disk.home + "/Documents") == [])
    #expect(try disk.write(project + "/a.txt", in: project) == nil)
  }

  /// Swift takes a slash and a combining accent behind it for one character, the disk doesn't.
  @Test func aNameWithACombiningAccentRightBehindAGuardedName() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let guarded = try disk.project("home/Documents/\u{301}app")
    #expect(try disk.write(guarded + "/a.txt", in: guarded) == .guardedPlace)
    let project = try disk.project("home/app")
    try disk.link(project + "/out", to: "../Documents/\u{301}app")
    #expect(try disk.write(project + "/out/a.txt", in: project) == .guardedPlace)
    #expect(disk.asked(at: disk.home + "/Documents") == [])
  }

  @Test func aProjectThatIsALinkIntoAGuardedFolder() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    try disk.project("home/Documents/app")
    let link = disk.home + "/app"
    try disk.link(link, to: disk.home + "/Documents/app")
    #expect(try disk.write(link + "/a.txt", in: link) == .guardedPlace)
    #expect(disk.asked(at: disk.home + "/Documents") == [])
  }

  @Test func anotherDisk() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/drive/app")
    let drive = disk.home + "/drive"
    let ordinary = try disk.project("home/app")
    try disk.link(ordinary + "/out", to: project)
    #expect(try disk.write(project + "/a.txt", in: project) == nil)
    disk.forgetWhatWasAsked()
    disk.change { path, look in
      path == drive || path.hasPrefix(drive + "/") ? .folder(disk: disk.number + 1) : look
    }
    #expect(try disk.write(project + "/a.txt", in: project) == .guardedPlace)
    #expect(try disk.write(ordinary + "/out/a.txt", in: ordinary) == .guardedPlace)
    #expect(Set(disk.asked(at: drive)) == [drive])
    #expect(try disk.write(ordinary + "/a.txt", in: ordinary) == nil)
  }

  /// The disk of "/" may be passed on the way to the home's, and that is all.
  @Test func aPlaceOnTheDiskOfTheSystemWhileTheHomeIsOnAnother() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    let beside = try disk.project("beside/app")
    try disk.link(disk.home + "/up", to: "..")
    let home = disk.home
    disk.change { path, look in
      guard look.disk != nil else { return look }
      return .folder(disk: path == home || path.hasPrefix(home + "/") ? 2 : 1)
    }
    let places = try #require(disk.places())
    #expect(places.place(of: project) == project)
    #expect(places.place(of: project + "/..") == home)
    for path in [beside, beside + "/new.txt", home + "/..", home + "/up", project + "/../..", "/private"] {
      #expect(places.place(of: path) == nil, "\(path)")
    }
    #expect(try disk.write(beside + "/a.txt", in: beside) == .guardedPlace)
  }

  @Test func aFolderThatMayNotBeLookedInto() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/closed/app")
    let closed = disk.home + "/closed"
    #expect(try disk.write(project + "/a.txt", in: project) == nil)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed) }
    try #require(MacGuardedPlaces.Calls.live.look(project) == .unknown)
    #expect(try disk.write(project + "/a.txt", in: project) == .guardedPlace)
    #expect(disk.places()?.place(of: project) == nil)
  }

  @Test func nothingLeadsUpAgainFromWhatIsNoFolder() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    let places = try #require(disk.places())
    for path in [
      project + "/nothing/..", project + "/nothing/../a.txt", project + "/a.txt/..", project + "/a.txt/../a.txt",
    ] {
      #expect(places.place(of: path) == nil, "\(path)")
    }
    #expect(places.place(of: project + "/./../app/a.txt") == project + "/a.txt")
  }

  @Test func aPlaceThatCannotBeTold() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    try disk.link(project + "/loop", to: "loop")
    #expect(try disk.write(project + "/loop/a.txt", in: project) == .guardedPlace)
    for unknown in [disk.home, project, project + "/a.txt"] {
      disk.change { path, look in path == unknown ? .unknown : look }
      #expect(try disk.write(project + "/a.txt", in: project) == .guardedPlace, "\(unknown)")
    }
    disk.change { $1 }
    #expect(try disk.write(project + "/a.txt", in: project) == nil)
    for path in ["/.vol/1/2/a.txt", "/.nofollow" + project + "/a.txt", "/.resolve/1" + project + "/a.txt"] {
      #expect(try #require(disk.places()).place(of: path) == nil, "\(path)")
    }
    #expect(disk.asked(at: "/.vol") + disk.asked(at: "/.nofollow") + disk.asked(at: "/.resolve") == [])
  }

  /// The project is only there in what the stand-in says, so whoever opened it first would find nothing.
  @Test func nothingIsOpenedBeforeThePlaceIsKnown() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let ghost = disk.home + "/ghost"
    disk.pretend(ghost, leadsTo: "Documents")
    #expect(try disk.write(ghost + "/a.txt", in: ghost) == .guardedPlace)
    let project = try disk.project("home/app")
    let inside = project + "/ghost"
    disk.pretend(inside, leadsTo: "../Music")
    #expect(try disk.write(inside + "/a.txt", in: project) == .guardedPlace)
    #expect(try disk.write(inside + "/deeper/a.txt", in: project) == .guardedPlace)
  }

  @Test func aFolderSwappedForALinkAfterTheWalkIsNotFollowed() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    let file = try disk.scratch.makeFile("home/app/folder/a.txt", contents: "one\n")
    try disk.scratch.makeFile("home/away/a.txt", contents: "one\n")
    disk.after(file) { try disk.swap(project + "/folder", forALinkTo: disk.home + "/away") }
    #expect(try disk.write(file, in: project) == .guardedPlace)
    #expect(disk.hasSwapped)
  }

  @Test func aFileSwappedForALinkAfterTheWalkIsNotFollowed() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    let away = try disk.scratch.makeFile("home/away.txt", contents: "one\n")
    disk.after(project + "/a.txt") { try disk.swap(project + "/a.txt", forALinkTo: away) }
    #expect(try disk.write(project + "/a.txt", in: project) == .guardedPlace)
    #expect(disk.hasSwapped)
  }

  @Test func aProjectSwappedForALinkAfterTheWalkIsNotFollowed() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    try disk.project("home/away")
    disk.after(project) { try disk.swap(project, forALinkTo: disk.home + "/away") }
    #expect(try disk.write(project + "/a.txt", in: project) == .outsideTheProject)
    #expect(disk.hasSwapped)
  }

  @Test func openingRefusesALinkAnywhereWhenItIsTold() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let project = try disk.project("home/app")
    try disk.link(disk.home + "/linked", to: project)
    try disk.link(project + "/b.txt", to: "a.txt")
    for path in [disk.home + "/linked/a.txt", disk.home + "/linked", project + "/b.txt"] {
      #expect(DeviceOpenFile.realPlace(path) != nil, "\(path)")
      #expect(DeviceOpenFile.realPlace(path, links: .refused) == nil, "\(path)")
    }
    #expect(DeviceOpenFile.realPlace(project + "/a.txt", links: .refused) == project + "/a.txt")
    let folder = try DeviceOpenFile(project, links: .refused)
    #expect(try DeviceOpenFile("b.txt", in: folder).place == project + "/a.txt")
    #expect((try? DeviceOpenFile("b.txt", in: folder, links: .refused)) == nil)
    #expect(try DeviceOpenFile("a.txt", in: folder, links: .refused).place == project + "/a.txt")
    let handler = RemoteFileRequestHandler(kageVersion: nil)
    let link = disk.home + "/linked"
    let following = DeviceGateFiles(projectRoots: [link], homes: [disk.home], handler: handler)
    let refusing = DeviceGateFiles(projectRoots: [link], homes: [disk.home], handler: handler, links: .refused)
    #expect(following.isInsideProject(project + "/a.txt"))
    #expect(!refusing.isInsideProject(project + "/a.txt"))
  }

  @Test func theReaderOpensOnlyWithLinksRefusedAndTheWalkOpensNothing() throws {
    let opens = /(?:DeviceOpenFile|DeviceGateFiles|DeviceOpenFile\.realPlace)\((?:[^()]|\([^()]*\))*\)/
    var count = 0
    for (name, text) in try KageSources.changeFiles() {
      for open in text.matches(of: opens) {
        count += 1
        #expect(open.output.contains("links: .refused"), "\(name): \(open.output)")
      }
      #expect(!text.contains("canonicalPath"), "\(name)")
    }
    #expect(count >= 4)
    let walk = KageSources.root.appending(path: "supacode/DeviceGate/MacGuardedPlaces.swift")
    let text = try String(contentsOf: walk, encoding: .utf8)
    #expect(text.contains("lstat(") && text.contains("readlink("))
    for token in [
      "open", "FileManager", "FileHandle", "contentsOf", "URL(", "realpath", "realPlace", "fcntl", "scandir",
    ]
    where text.replacing("opening", with: "").replacing("opens", with: "").contains(token) {
      Issue.record("the walk has \(token)")
    }
  }
}

/// A made-up home in a temporary folder, and a record of every place that is asked for.
private nonisolated final class MadeUpDisk: @unchecked Sendable {
  typealias Look = MacGuardedPlaces.Look

  let scratch: RemoteFileScratchDirectory
  let home: String
  let number: dev_t
  var account: String?
  var users: String
  /// Nothing of the real disk is looked at: whatever is asked for is a folder.
  var isWhollyMadeUp = false
  private(set) var record: [String] = []
  private var says: (String, Look) -> Look = { $1 }
  private var pretended: (link: String, target: String)?
  private var swapping: (place: String, swap: () throws -> Void)?
  private(set) var hasSwapped = false

  init() throws {
    scratch = try RemoteFileScratchDirectory()
    home = try scratch.makeDirectory("home")
    (account, users) = (home, scratch.path)
    var info = Darwin.stat()
    try #require(lstat(home, &info) == 0)
    number = info.st_dev
  }

  func remove() { scratch.remove() }

  @discardableResult
  func project(_ name: String) throws -> String {
    try scratch.makeFile(name + "/a.txt", contents: "one\n")
    return scratch.path + "/" + name
  }

  func link(_ path: String, to target: String) throws {
    try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
  }

  func swap(_ path: String, forALinkTo target: String) throws {
    try FileManager.default.moveItem(atPath: path, toPath: path + ".moved")
    try link(path, to: target)
  }

  func change(_ says: @escaping (String, Look) -> Look) { self.says = says }

  /// A link that is only there in what this stand-in says.
  func pretend(_ link: String, leadsTo target: String) {
    says = { path, look in path == link ? .link : look }
    pretended = (link, target)
  }

  /// Once, right after the place was asked for.
  func after(_ place: String, _ swap: @escaping () throws -> Void) { swapping = (place, swap) }

  func forgetWhatWasAsked() { record = [] }

  func asked(at place: String) -> [String] { record.filter { DeviceOpenFile.contains($0, in: place) } }

  func places() -> MacGuardedPlaces? { MacGuardedPlaces(calls: calls) }

  func write(_ path: String, in project: String) throws -> ClaudeFileChange.Silence? {
    let message = ClaudeChangeProject.message("Write", ["file_path": path, "content": "two\n"])
    return ClaudeFileChangeReader(project: project, calls: calls)
      .change(of: try JSONSerialization.data(withJSONObject: message)).problem
  }

  private var calls: MacGuardedPlaces.Calls {
    MacGuardedPlaces.Calls(
      look: { path in
        self.record.append(path)
        guard !self.isWhollyMadeUp else { return .folder(disk: self.number) }
        let look = self.says(path, MacGuardedPlaces.Calls.live.look(path))
        if let swapping = self.swapping, swapping.place == path {
          self.swapping = nil
          do {
            try swapping.swap()
            self.hasSwapped = true
          } catch { Issue.record(error) }
        }
        return look
      },
      target: { path in
        self.record.append(path)
        if let pretended = self.pretended, pretended.link == path { return pretended.target }
        return MacGuardedPlaces.Calls.live.target(path)
      },
      home: { self.account }, users: users)
  }
}
