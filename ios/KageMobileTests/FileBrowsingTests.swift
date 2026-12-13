import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct FileBrowsingTests {
  @Test(.timeLimit(.minutes(2)))
  func aWorktreeOpensWithTheFoldersAndFilesTheMacReportsFoldersFirst() async throws {
    let phone = BrowsingPhone(try await .paired())
    let notes = phone.paired.bench.folder.appending(path: "projects/notes")
    try? FileManager.default.removeItem(at: notes)
    try FileManager.default.createDirectory(at: notes.appending(path: "beta"), withIntermediateDirectories: true)
    for name in ["file10.txt", "file9.txt", "Alpha.txt", ".hidden"] {
      try Data(repeating: 1, count: name.count).write(to: notes.appending(path: name))
    }
    try await phone.becomes { $0.macs.first?.snapshot != nil }
    guard case .projects(let projects) = ProjectsContent(phone.state.shownMacs).macs[0].list else {
      Issue.record("no projects")
      return
    }
    let worktree = try #require(projects.last?.worktrees.first?.files)
    #expect(worktree == .init(mac: phone.paired.mac.id, name: "notes", path: notes.path(percentEncoded: false)))

    phone.store.send(.filesTapped(worktree))
    try await phone.settles()
    #expect(phone.content?.title == "notes")
    #expect(phone.content?.notice == nil)
    guard case .folder(let rows) = phone.content?.shown else {
      Issue.record("no folder: \(String(describing: phone.content))")
      return
    }
    #expect(rows.map(\.name) == ["beta", "Alpha.txt", "file9.txt", "file10.txt"])
    #expect(rows.map(\.isFolder) == [true, false, false, false])
    #expect(rows.map(\.size) == [nil, 9, 9, 10])
  }

  @Test(.timeLimit(.minutes(2)))
  func foldersAndFilesWithAnyNameOpenAndGoingBackShowsTheFolderAgainWithoutAsking() async throws {
    let phone = BrowsingPhone(try await .paired())
    let folder = try ProjectFolder(phone.paired.bench)
    let names = [
      "with space", "100% %20.txt", "two\nlines", "🚀 emoji", "a\"quote\\", "ünïcode", "#?&=.md", "-rf", "~",
    ]
    for name in names {
      try folder.folder("nested/" + name)
      try folder.file("nested/" + name + "/" + name + "!", Data("hello \(name)".utf8))
    }
    try await phone.browse(folder)
    try await phone.open("nested")
    #expect(Set(phone.content?.shown?.names ?? []) == Set(names))

    for name in names {
      try await phone.open(name)
      #expect(phone.content?.shown?.names == [name + "!"])
      try await phone.open(name + "!")
      #expect(phone.content?.shown == .file(.text(FileText("hello \(name)"))), "\(name)")
      try await phone.back()
      try await phone.back()
      #expect(Set(phone.content?.shown?.names ?? []) == Set(names))
    }
    #expect(try phone.paired.gateActions(on: folder.path("nested")) == ["files list"])
    #expect("two\nlines\u{7F}".fileNameOnOneLine == "two␊lines␡")
  }

  @Test(.timeLimit(.minutes(2)))
  func hiddenFilesShowOnlyWhenAskedForAlsoInFoldersOpenedBefore() async throws {
    let phone = BrowsingPhone(try await .paired())
    let folder = try ProjectFolder(phone.paired.bench)
    for name in ["seen", ".env", "sub/inner", "sub/.inner"] { try folder.file(name) }
    try await phone.browse(folder)
    #expect(phone.content?.shown?.names == ["sub", "seen"])
    try await phone.open("sub")
    try await phone.send(.showsHiddenChanged(true))
    #expect(phone.content?.shown?.names == [".inner", "inner"])
    try await phone.back()
    #expect(phone.content?.shown?.names == ["sub", ".env", "seen"])
    try await phone.send(.showsHiddenChanged(false))
    #expect(phone.content?.shown?.names == ["sub", "seen"])
  }

  @Test(.timeLimit(.minutes(2)))
  func linksAreShownAsTheMacReportsThemAndOneThatLeavesTheProjectsCannotBeOpened() async throws {
    let phone = BrowsingPhone(try await .paired())
    let folder = try ProjectFolder(phone.paired.bench)
    try folder.file("real/inside.txt", Data("inside".utf8))
    let secret = phone.paired.bench.folder.appending(path: "secret-\(UUID().uuidString)").path(percentEncoded: false)
    try Data("SECRET".utf8).write(to: URL(filePath: secret))
    try folder.link("folder link", to: folder.path("real"))
    try folder.link("file link", to: "real/inside.txt")
    try folder.link("gone", to: "nowhere")
    try folder.link("out", to: secret)
    try await phone.browse(folder)
    guard case .folder(let rows) = phone.content?.shown else {
      Issue.record("no folder")
      return
    }
    #expect(rows.map(\.name) == ["folder link", "real", "file link", "gone", "out"])
    #expect(rows.map(\.isLink) == [true, false, true, true, true])
    #expect(rows.map(\.place?.kind) == [.folder, .folder, .file, nil, nil])

    try await phone.open("folder link")
    #expect(phone.content?.shown?.names == ["inside.txt"])
    try await phone.back()
    try await phone.open("file link")
    #expect(phone.content?.shown == .file(.text(FileText("inside"))))
    try await phone.back()

    let out = FilesFeature.Place(path: folder.path("out"), name: "out", kind: .file)
    try await phone.send(.pathChanged([out]))
    #expect(phone.content?.shown == nil)
    #expect(phone.content?.notice?.text == "The Mac doesn't show this file to this device.")
  }

  @Test(.timeLimit(.minutes(2)))
  func aFolderRemovedWhileItIsOpenSaysSoAndTryAgainShowsItWhenItIsBack() async throws {
    let phone = BrowsingPhone(try await .paired())
    let folder = try ProjectFolder(phone.paired.bench)
    try folder.file("sub/one")
    try await phone.browse(folder)
    try await phone.open("sub")
    try folder.remove("sub")
    try await phone.send(.refreshed)
    #expect(phone.content?.shown == nil)
    #expect(phone.content?.notice == .init(text: "This folder is no longer on the Mac.", offersTryAgain: true))

    try folder.file("sub/two")
    try await phone.send(.refreshed)
    #expect(phone.content?.shown?.names == ["two"])
    #expect(phone.content?.notice == nil)
    try folder.file("three")
    try await phone.back()
    #expect(phone.content?.shown?.names == ["sub"])
    try await phone.send(.refreshed)
    #expect(phone.content?.shown?.names == ["sub", "three"])
  }

  @Test(.timeLimit(.minutes(2)))
  func whenTheConnectionGoesWhatIsShownStaysNotLiveAndIsLoadedAgainOnTheNextOne() async throws {
    let phone = BrowsingPhone(try await .paired())
    let folder = try ProjectFolder(phone.paired.bench)
    try folder.file("sub/one")
    try await phone.browse(folder)
    try await phone.open("sub")

    phone.store.send(.onScreenChanged(false))
    try await phone.becomes { $0.files?.open == nil }
    #expect(phone.content?.shown?.names == ["one"])
    #expect(phone.content?.notice?.text.hasPrefix("Not live.") == true)
    try folder.file("sub/two")
    try folder.file("three")

    phone.store.send(.onScreenChanged(true))
    try await phone.becomes { $0.files?.pages.last?.shown?.names == ["one", "two"] }
    #expect(phone.content?.notice == nil)
    try await phone.back()
    try await phone.becomes { $0.files?.pages.last?.shown?.names == ["sub", "three"] }
  }
}
