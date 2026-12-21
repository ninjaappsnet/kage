import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// What a message of Claude names, opened over its chat with the pages of the file browser.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct FilesFeatureTests {
  @Test
  func aNamedFolderShowsItsFilesAndTheOnesInTheFoldersBelowIt() async {
    let phone = await NamedPhone("/tmp/out")
    #expect(phone.content?.title == "out")
    #expect(phone.asks == [.stat("/tmp/out")], "the app can't know yet whether it is a folder")
    await phone.isFolder(0)
    #expect(phone.asks.last == .list("/tmp/out", showsHidden: false))
    await phone.answer(1, .entries([.file("a.txt"), .folder("sub")]))
    #expect(phone.content?.shown?.names == ["sub", "a.txt"])
    #expect(phone.content?.notice == nil)

    await phone.send(.pathChanged([.init(path: "/tmp/out/sub", name: "sub", kind: .folder)]))
    #expect(phone.asks.last == .list("/tmp/out/sub", showsHidden: false))
    await phone.answer(2, .entries([.file("b.txt")]))
    #expect(phone.content?.shown?.names == ["b.txt"])
    await phone.send(.pathChanged([]))
    #expect(phone.content?.shown?.names == ["sub", "a.txt"])
    #expect(phone.asks.count == 3, "going back asks the Mac again")
  }

  @Test
  func aNamedFileShowsWhatIsInIt() async {
    let phone = await NamedPhone("/tmp/out/notes.txt")
    await phone.isFile(0, Data("some notes".utf8))
    #expect(phone.asks == [.stat("/tmp/out/notes.txt"), .read("/tmp/out/notes.txt", largest: FileContent.largestText)])
    #expect(phone.content?.title == "notes.txt")
    #expect(phone.content?.shown == .file(.text(FileText("some notes"))))
  }

  @Test
  func hiddenFilesOfANamedFolderShowWhenAskedFor() async {
    let phone = await NamedPhone("/tmp/out")
    await phone.isFolder(0)
    await phone.answer(1, .entries([.file("a.txt")]))
    #expect(phone.content?.canHideFiles == true)
    await phone.send(.showsHiddenChanged(true))
    await phone.isFolder(2)
    #expect(phone.asks.last == .list("/tmp/out", showsHidden: true))
    await phone.answer(3, .entries([.file(".env"), .file("a.txt")]))
    #expect(phone.content?.shown?.names == [".env", "a.txt"])
  }

  @Test
  func aNamedFileHasNoHiddenFilesToShowAndIsNotReadAgainForThem() async {
    let phone = await NamedPhone("/tmp/notes.txt")
    await phone.isFile(0, Data("some notes".utf8))
    #expect(phone.content?.canHideFiles == false)
    await phone.send(.showsHiddenChanged(true))
    #expect(phone.asks.count == 2)
  }

  @Test
  func onlyMarkdownIsFormattedAndItsSourceIsOneSwitchAway() async {
    let phone = await NamedPhone("/tmp/plan.md")
    await phone.isFile(0, Data("# Plan".utf8))
    #expect(phone.content?.isFormatted == true)
    #expect(phone.content?.hasSource == true)
    await phone.send(.showsSourceChanged(true))
    #expect(phone.content?.isFormatted == false)
    #expect(phone.content?.hasSource == true)
    #expect(phone.content?.shown == .file(.text(FileText("# Plan"))))
    #expect(phone.asks.count == 2, "the source is read again")

    let text = await NamedPhone("/tmp/plan.txt")
    await text.isFile(0, Data("# Plan".utf8))
    #expect(text.content?.isFormatted == false)
    #expect(text.content?.hasSource == false)
  }

  @Test(arguments: ["README.md", "Notes.MARKDOWN", "a b.md"])
  func markdownIsKnownByItsName(name: String) { #expect(FileMarkdown.isNamedLikeOne(name)) }

  @Test(arguments: ["README", "md", ".md.txt", "notes.txt"])
  func otherFilesAreNoMarkdown(name: String) { #expect(!FileMarkdown.isNamedLikeOne(name)) }

  private static let refusals: [(any Error, String)] = [
    (RemoteFileError(code: .notFound, message: "x"), "There is nothing at this place on the Mac."),
    (RemoteFileError(code: .permission, message: "x"), "The Mac doesn't show this to this device."),
    (RemoteFileError(code: .conflict, message: "x"), "This conversation is over. The tab has another one now."),
    (RemoteFileError(code: .badRequest, message: "x"), "Only folders, text and images can be shown."),
    (RemoteFileError(code: .inputOutput, message: "x"), "The Mac couldn't read this."),
    (
      RemoteFileError(code: .permission, message: DeviceGateRefusal.unknownTarget.message),
      "Claude has ended in this tab, so what it named can't be opened."
    ),
    (
      MacFilesProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.unknownTarget.message),
      "Claude has ended in this tab, so what it named can't be opened."
    ),
    (
      RemoteFileError(code: .permission, message: DeviceGateRefusal.kageNotRunning.message),
      "Kage isn't running on this Mac."
    ),
    (
      MacFilesProblem.refused(exitStatus: 77, reason: DeviceGateRefusal.unknownAction.message),
      "Update Kage on this Mac to see this."
    ),
  ]

  @Test(arguments: 0..<9)
  func whatCannotBeOpenedSaysWhyInWords(index: Int) async {
    let (error, words) = Self.refusals[index]
    let phone = await NamedPhone("/tmp/plan.md")
    await phone.fail(0, error)
    #expect(phone.content?.shown == nil)
    #expect(phone.words == words)
  }

  @Test
  func aFileTooLargeOrOfNoKindTheAppShowsSaysSo() async {
    let phone = await NamedPhone("/tmp/picture.png")
    await phone.answer(0, .info(.init(kind: .file, size: 30_000_000, mtime: 0)))
    #expect(phone.content?.shown == .file(.notShown(size: 30_000_000, .tooLarge)))
    #expect(phone.asks.count == 1, "a file too large is read")
    await phone.tap("/tmp/app.bin")
    await phone.isFile(1, Data([0, 1, 2, 3]))
    #expect(phone.content?.shown == .file(.notShown(size: 4, .neitherTextNorImage)))
  }

  @Test
  func anAnswerForAFileThatWasClosedIsNotShownInTheOneOpenedAfterIt() async {
    let phone = await NamedPhone("/tmp/out")
    await phone.send(ProjectsFeature.Action.named(.dismiss))
    #expect(phone.named == nil)
    await phone.tap("/tmp/out", conversation: "second")
    #expect(phone.asks.count == 2)
    let before = phone.named
    await phone.fail(0, RemoteFileError(code: .conflict, message: "x"))
    #expect(phone.named == before, "an answer to an earlier opening was shown")
    await phone.isFolder(1)
    await phone.answer(2, .entries([.file("new")]))
    #expect(phone.content?.shown?.names == ["new"])
  }

  @Test
  func whatIsOpenStaysWhileTheConnectionIsGoneAndIsLoadedAgainAfterwards() async {
    let phone = await NamedPhone("/tmp/out")
    await phone.isFolder(0)
    await phone.answer(1, .entries([.file("first")]))
    await phone.reconnect()
    #expect(phone.content?.shown?.names == ["first"])
    #expect(phone.words == "Not live. Loading again…")
    await phone.isFolder(2)
    await phone.answer(3, .entries([.file("second")]))
    #expect(phone.content?.shown?.names == ["second"])
    #expect(phone.scripted.named.count == 2)
  }
}
