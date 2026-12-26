import ComposableArchitecture
import Foundation
import MarkdownUI
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension NamedFilesTests {
  private struct Chat {
    let app: AppWithMac
    let reader: AccessibilityClient

    @MainActor var list: ChatCollectionView? { app.window.first(ChatCollectionView.self) }
    @MainActor var files: ScriptedFiles { app.mac.namedFiles }
    @MainActor var isCovered: Bool { app.window.window.rootViewController?.presentedViewController != nil }

    @MainActor func tap(_ path: String) {
      app.send(.projects(.namedFileTapped(.scripted(path, on: app.paired.id))))
    }

    @MainActor func isFile(_ contents: Data) async throws {
      try #require(await app.window.becomes { files.asks.count == 1 })
      files.answer(0, .success(.info(RemoteFileStatResult(kind: .file, size: Int64(contents.count), mtime: 0))))
      try #require(await app.window.becomes { files.asks.count == 2 })
      files.answer(1, .success(.contents(contents)))
    }
  }

  private static func text(_ number: Int) -> String {
    "Number \(number). " + Array(repeating: "Some words that fill a line or two.", count: 4).joined(separator: " ")
  }

  private static func talk(_ count: Int) -> ChatPages {
    ChatPages(rows: (1...count).map { .assistant(text: text($0)) })
  }

  private func openChat(_ page: DeviceChatPage) async throws -> Chat {
    let app = try AppWithMac()
    let reader = AccessibilityClient(app.window)
    try #require(await app.connects(answering: .withClaude()))
    app.open(MacSnapshot.firstTab)
    try #require(await app.window.becomes { !app.mac.chats.isEmpty }, "no chat is opened")
    app.mac.sendChat(.opened(page))
    return Chat(app: app, reader: reader)
  }

  @Test(.timeLimit(.minutes(1)))
  func goingBackLeadsToTheSamePlaceInTheChatWhichWentOnMeanwhile() async throws {
    let talk = Self.talk(45)
    let chat = try await openChat(talk.page(1...40))
    try #require(await chat.reader.finds(Self.text(40)) != nil)
    let list = try #require(chat.list)
    for _ in 1...6 {
      list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y - 300), animated: false)
      list.layoutIfNeeded()
    }
    var onScreen: (label: String, top: CGFloat)?
    _ = await chat.app.window.becomes {
      onScreen = chat.reader.messages.first { $0.label.hasPrefix("Number") && (200..<600).contains($0.top) }
      return onScreen != nil
    }
    let read = try #require(onScreen, "\(chat.reader.labels)")

    chat.tap("/tmp/notes.txt")
    try await chat.isFile(Data("some notes".utf8))
    #expect(await chat.reader.finds("some notes") != nil, "\(chat.reader.labels)")
    chat.app.mac.sendChat(.added(talk.page(41...45)))
    #expect(await chat.app.window.becomes { list.numberOfItems(inSection: 0) == 45 }, "the list didn't take the rows")
    #expect(try #require(await chat.reader.finds("Done")).accessibilityActivate())
    #expect(await chat.app.window.becomes { !chat.isCovered && chat.app.state.projects.named == nil })

    let after = try #require(chat.reader.element(read.label), "what was read went away: \(chat.reader.labels)")
    #expect(abs(after.accessibilityFrame.minY - read.top) < 2, "moved by \(after.accessibilityFrame.minY - read.top)")
    #expect(chat.app.mac.allChats.count == 1, "the chat was opened again")
    #expect(chat.app.state.projects.openTab?.tab == MacSnapshot.firstTab)
  }

  @Test(.timeLimit(.minutes(1)))
  func aNamedFolderLeadsToItsFilesAndDoneBackToTheChat() async throws {
    let chat = try await openChat(Self.talk(1).page(1...1))
    chat.tap("/tmp/out")
    try #require(await chat.app.window.becomes { chat.files.asks.count == 1 })
    chat.files.answer(0, .success(.info(RemoteFileStatResult(kind: .dir, size: 0, mtime: 0))))
    try #require(await chat.app.window.becomes { chat.files.asks.count == 2 })
    chat.files.list(1, "Row.swift")
    let row = try #require(await chat.reader.finds { $0.contains("Row.swift") }, "\(chat.reader.labels)")
    #expect(row.accessibilityActivate())
    try #require(await chat.app.window.becomes { chat.files.asks.count == 3 })
    #expect(chat.files.asks.last == .stat("/tmp/out/Row.swift"))
    #expect(try #require(await chat.reader.finds("Done")).accessibilityActivate())
    #expect(await chat.app.window.becomes { !chat.isCovered })
    #expect(await chat.reader.finds(Self.text(1)) != nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func tappingAFileBelowAMessageOpensItAsThatMessageNamesIt() async throws {
    var talk = Self.talk(3)
    talk.names = [2: ["/tmp/out/a.txt"]]
    let chat = try await openChat(talk.page(1...3))
    try #require(await chat.reader.finds(Self.text(3)) != nil)
    let rows = try #require(chat.app.connection?.chat.rows)

    #expect(try #require(await chat.reader.finds("a.txt, in /tmp/out")).accessibilityActivate())
    try #require(await chat.app.window.becomes { chat.app.state.projects.named != nil }, "nothing was opened")
    try await chat.isFile(Data("some notes".utf8))
    #expect(await chat.reader.finds("some notes") != nil, "\(chat.reader.labels)")
    let asked = DeviceNamedFile(conversation: rows.conversation, entry: ChatPages.id(row: 2), path: "/tmp/out/a.txt")
    #expect(chat.app.mac.named.map(\.file) == [asked])
    #expect(chat.app.mac.named.map(\.session) == [MacSnapshot.session(MacSnapshot.firstTab)])
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageWrittenInThePlaceOfACutOneShowsItsOwnFiles() async throws {
    var (talk, after) = (Self.talk(2), Self.talk(2))
    (talk.names, after.names) = ([2: ["/tmp/out/early.txt"]], [2: ["/tmp/out/later.txt"]])
    after.conversation = "rewound"
    let chat = try await openChat(talk.page(1...2))
    #expect(await chat.reader.finds("early.txt, in /tmp/out") != nil, "\(chat.reader.labels)")
    chat.app.mac.sendChat(.opened(after.page(1...2)))
    #expect(await chat.reader.finds("later.txt, in /tmp/out") != nil, "\(chat.reader.labels)")
    #expect(chat.reader.element("early.txt, in /tmp/out") == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func whyNothingIsShownKeepsItsDistanceFromTheEdgesAlsoInLargeText() async throws {
    let chat = try await openChat(Self.talk(1).page(1...1))
    chat.app.window.window.traitOverrides.preferredContentSizeCategory = .accessibilityLarge
    chat.tap("/tmp/gone.txt")
    try #require(await chat.app.window.becomes { chat.files.asks.count == 1 })
    chat.files.answer(0, .failure(RemoteFileError(code: .notFound, message: "No such file")))
    let words = try #require(await chat.reader.finds("There is nothing at this place on the Mac."))
    let width = chat.app.window.window.bounds.width
    #expect(words.accessibilityFrame.minX >= 16, "\(words.accessibilityFrame)")
    #expect(words.accessibilityFrame.maxX <= width - 16, "\(words.accessibilityFrame) of \(width)")
  }

  private static let markdown = """
    # The plan

    It **really** works, see [the guide](https://example.com/guide) or https://example.com/plain.

    ![a diagram](https://example.com/diagram.png)

    - one
    - two
    """

  @Test(.timeLimit(.minutes(1)))
  func markdownIsFormattedAndItsSourceIsInTheOptions() async throws {
    let chat = try await openChat(Self.talk(1).page(1...1))
    chat.tap("/tmp/plan.md")
    try await chat.isFile(Data(Self.markdown.utf8))
    let words = "It really works, see the guide or https://example.com/plain."
    #expect(await chat.reader.finds(words) != nil, "\(chat.reader.labels)")
    #expect(chat.reader.element("The plan") != nil)
    let source = try #require(await chat.reader.barMenuItem("Show Source", inMenuOf: "Options"))
    source.performWithSender(nil, target: nil)
    #expect(await chat.reader.finds("# The plan") != nil, "\(chat.reader.labels)")
    #expect(chat.reader.element("The plan") == nil)
  }

  @Test(.timeLimit(.minutes(1)))
  func nothingInAMarkdownFileIsALinkOrIsLoaded() async throws {
    let asChat = try ShownWindow(ChatMarkdown(text: Self.markdown))
    let chatReader = AccessibilityClient(asChat)
    #expect(await asChat.becomes { !chatReader.links.isEmpty }, "the check can't see a link: \(chatReader.labels)")

    let window = try ShownWindow(FileMarkdownView(text: FileText(Self.markdown)))
    let reader = AccessibilityClient(window)
    #expect(await reader.finds { $0.contains("the guide") } != nil, "\(reader.labels)")
    #expect(reader.links.isEmpty, "\(reader.links)")
  }

  @Test(.timeLimit(.minutes(1)))
  func noPictureOfAMarkdownFileIsAskedForOverTheNetwork() async throws {
    let network = try LocalListener()
    let text = "![a diagram](\(network.address)/a.png)\n\nWords around ![another](\(network.address)/b.png) one."
    let window = try ShownWindow(FileMarkdownView(text: FileText(text)))
    let reader = AccessibilityClient(window)
    #expect(await reader.finds("a diagram") != nil, "\(reader.labels)")
    #expect(await window.becomes(within: 2) { network.wasAsked } == false)

    let loading = try ShownWindow(Markdown(text))
    #expect(await loading.becomes { network.wasAsked }, "the check can't see a picture being asked for")
  }

  @Test
  func linksInMarkdownLeaveTheirTextAlsoInsideListsTablesAndAroundPictures() {
    let linked = MarkdownContent(
      """
      See [the **guide**](https://example.com).

      > - [one](a.md)

      | [head](b) |
      |---|
      | [cell](c) |

      [![picture](d.png)](https://example.com/e)
      """
    ).withoutLinks()
    let markdown = linked.renderMarkdown()
    #expect(markdown.ranges(of: "](").count == 1 && markdown.contains("![picture](d.png)"), "\(markdown)")
    for word in ["See the **guide**.", "one", "head", "cell"] { #expect(markdown.contains(word), "\(markdown)") }
  }

  @Test(.timeLimit(.minutes(1)))
  func markdownWithAPartTooLongToLayOutIsShownAsItWasWritten() async throws {
    let table =
      "# Numbers\n\n| a | b |\n|---|---|\n" + String(repeating: "| one cell | another cell |\n", count: 30_000)
    let window = try ShownWindow(FileMarkdownView(text: FileText(table)))
    let reader = AccessibilityClient(window)
    let start = ContinuousClock.now
    #expect(await reader.finds("Too long to be formatted.") != nil, "\(reader.labels)")
    #expect(await reader.finds("# Numbers") != nil, "\(reader.labels)")
    #expect(ContinuousClock.now - start < .seconds(8))
  }

  @Test(.timeLimit(.minutes(1)))
  func aLongMarkdownFileIsDrawnLazilyAndItsEndIsReached() async throws {
    let text = (1...6_000).map { "## Part \($0)\n\nSome words about part \($0) of the file.\n" }.joined(separator: "\n")
    let window = try ShownWindow(FileMarkdownView(text: FileText(text)))
    let reader = AccessibilityClient(window)
    let start = ContinuousClock.now
    #expect(await reader.finds("Part 1") != nil, "\(reader.labels)")
    #expect(ContinuousClock.now - start < .seconds(5))
    let scroll = try #require(window.first(UIScrollView.self))
    #expect(
      await window.becomes(within: 20) {
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
        return reader.element("Part 6000") != nil
      }, "\(reader.labels.suffix(3))")
  }
}

extension NamedFilesTests {
  @MainActor
  private final class Opened {
    var files: [(ChatLine.ID, ChatFile)] = []
    nonisolated deinit {}
  }

  private static func files(_ count: Int) -> [ChatFile] {
    (1...count).map { ChatFile(text: "docs/file\($0).txt", path: "/app/docs/file\($0).txt") }
  }

  private func showChat(
    _ lines: [ChatLine], _ opened: Opened
  ) throws -> (ShownWindow, AccessibilityClient) {
    let store = Store(initialState: ChatFeature.State()) { ChatFeature() }
    let window = try ShownWindow(
      ChatLines(
        store: store, lines: lines, hasOlder: false, reachesUnder: .all,
        sent: SentMessageActions(sendAgain: { _ in }, remove: { _ in }, openTerminal: {}),
        onOpenFile: { opened.files.append(($0, $1)) }, onOpenTerminal: {}))
    return (window, AccessibilityClient(window))
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageShowsAtMostFiveFilesBelowItsTextAndAllOfThemOnRequestWithoutJumping() async throws {
    let opened = Opened()
    let files = ["12": Self.files(7), "3": Self.files(5)]
    let lines = (1...12).map { ChatLine(id: "\($0)", kind: .reply(Self.text($0)), files: files["\($0)"] ?? []) }
    let (window, reader) = try showChat(lines, opened)
    let first = try #require(await reader.finds("file1.txt, in docs"), "\(reader.labels)")
    let text = try #require(reader.element(Self.text(12)))
    #expect(first.accessibilityFrame.minY >= text.accessibilityFrame.maxY - 1, "the files aren't below the text")
    #expect(reader.labels.filter { $0.hasSuffix("in docs") }.count == 5)
    #expect(first.accessibilityActivate())
    #expect(opened.files.map(\.0) == ["12"])
    #expect(opened.files.map(\.1) == [Self.files(1)[0]])

    let top = first.accessibilityFrame.minY
    #expect(try #require(reader.element("Show all 7")).accessibilityActivate())
    #expect(await window.becomes { reader.element("Show all 7") == nil })
    let same = try #require(reader.element("file1.txt, in docs"))
    #expect(abs(same.accessibilityFrame.minY - top) < 2, "the files moved by \(same.accessibilityFrame.minY - top)")
    #expect(await window.becomes { reader.element("file7.txt, in docs") != nil }, "\(reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aStepShowsTheFileItWroteWithoutBeingOpened() async throws {
    let opened = Opened()
    let step = ChatStep(toolUseID: "t1", name: "Write", summary: "/app/docs/file1.txt", outcome: .done, stepAt: "0.0")
    let (_, reader) = try showChat([ChatLine(id: "0.0", kind: .step(step), files: Self.files(1))], opened)
    let file = try #require(await reader.finds("file1.txt, in docs"), "\(reader.labels)")
    #expect(file.accessibilityActivate())
    #expect(opened.files.map(\.0) == ["0.0"])
  }

  @Test(.timeLimit(.minutes(1)))
  func aMessageThatNamesNothingShowsNoRows() async throws {
    let (_, reader) = try showChat([ChatLine(id: "1", kind: .reply("Nothing."))], Opened())
    #expect(await reader.finds("Nothing.") != nil)
    #expect(reader.labels == ["Nothing."])
  }
}
