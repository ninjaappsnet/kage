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
    let places = disk.places(answering: { _ in .there(disk: disk.number, isLink: false) })
    for home in ["/Users/made-up-person", "/users/made-up-person", "/System/Volumes/Data/Users/made-up-person"] {
      #expect(places.place(of: home + "/Pictures/app/a.txt") == nil, "\(home)")
      #expect(disk.asked(at: home + "/Pictures") == [], "\(home)")
      #expect(places.place(of: home + "/Developer/app/a.txt") == home + "/Developer/app/a.txt", "\(home)")
    }
  }

  @Test func aHomeNamedThroughTheDataVolume() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let data = "/System/Volumes/Data"
    let guarded = try disk.project("home/Documents/app")
    let ordinary = try disk.project("home/app")
    for homes in [[data + disk.home], [disk.home]] {
      #expect(try disk.write(guarded + "/a.txt", in: guarded, homes: homes) == .guardedPlace)
      #expect(try disk.write(data + guarded + "/a.txt", in: data + guarded, homes: homes) == .guardedPlace)
      #expect(try disk.write(ordinary + "/a.txt", in: ordinary, homes: homes) == nil)
    }
    #expect(disk.asked(at: disk.home + "/Documents") == [])
    #expect(disk.asked(at: data + disk.home + "/Documents") == [])
  }

  @Test func aHomeReachedThroughALink() throws {
    let disk = try MadeUpDisk()
    defer { disk.remove() }
    let guarded = try disk.project("home/Documents/app")
    let ordinary = try disk.project("home/app")
    let link = disk.scratch.path + "/linked-home"
    try disk.link(link, to: disk.home)
    #expect(try disk.write(guarded + "/a.txt", in: guarded, homes: [link]) == .guardedPlace)
    #expect(try disk.write(link + "/Documents/app/a.txt", in: link + "/Documents/app", homes: [link]) == .guardedPlace)
    #expect(try disk.write(ordinary + "/a.txt", in: ordinary, homes: [link]) == nil)
    #expect(disk.asked(at: disk.home + "/Documents") == [])
    #expect(disk.asked(at: link + "/Documents") == [])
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
      path == drive || path.hasPrefix(drive + "/") ? .there(disk: disk.number + 1, isLink: false) : look
    }
    #expect(try disk.write(project + "/a.txt", in: project) == .guardedPlace)
    #expect(try disk.write(ordinary + "/out/a.txt", in: ordinary) == .guardedPlace)
    #expect(Set(disk.asked(at: drive)) == [drive])
    #expect(try disk.write(ordinary + "/a.txt", in: ordinary) == nil)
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
      #expect(disk.places().place(of: path) == nil, "\(path)")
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
  private var record: [String] = []
  private var says: (String, Look) -> Look = { $1 }
  private var pretended: (link: String, target: String)?
  private var swapping: (place: String, swap: () throws -> Void)?
  private(set) var hasSwapped = false

  init() throws {
    scratch = try RemoteFileScratchDirectory()
    home = try scratch.makeDirectory("home")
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
    says = { path, look in path == link ? .there(disk: self.number, isLink: true) : look }
    pretended = (link, target)
  }

  /// Once, right after the place was asked for.
  func after(_ place: String, _ swap: @escaping () throws -> Void) { swapping = (place, swap) }

  func forgetWhatWasAsked() { record = [] }

  func asked(at place: String) -> [String] { record.filter { DeviceOpenFile.contains($0, in: place) } }

  func places(answering says: ((String) -> Look)? = nil) -> MacGuardedPlaces {
    if let says { change { path, look in path.hasPrefix(self.home) ? look : says(path) } }
    return MacGuardedPlaces(homes: [home], calls: calls)
  }

  func write(_ path: String, in project: String, homes: [String]? = nil) throws -> ClaudeFileChange.Silence? {
    let message = ClaudeChangeProject.message("Write", ["file_path": path, "content": "two\n"])
    return ClaudeFileChangeReader(project: project, homes: homes ?? [home], calls: calls)
      .change(of: try JSONSerialization.data(withJSONObject: message)).problem
  }

  private var calls: MacGuardedPlaces.Calls {
    MacGuardedPlaces.Calls(
      look: { path in
        self.record.append(path)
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
      })
  }
}
