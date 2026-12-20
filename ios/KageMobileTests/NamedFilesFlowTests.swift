import Foundation
import Testing

@testable import KageMobileKit

/// The whole way over SSH: a made-up conversation names files, and the real gate lets the app look at those.
@MainActor
@Suite(.serialized)
struct NamedFilesFlowTests {
  /// A folder outside every project.
  private struct Outside {
    let url: URL

    init() throws {
      url = try KageE2E().folder.appending(path: "outside-" + UUID().uuidString)
      try FileManager.default.createDirectory(at: url.appending(path: "sub"), withIntermediateDirectories: true)
    }

    func path(_ name: String = "") -> String {
      "/private" + url.path(percentEncoded: false).replacing("/private/tmp", with: "/tmp")
        + (name.isEmpty ? "" : "/" + name)
    }

    func file(_ name: String, _ contents: Data) throws { try contents.write(to: url.appending(path: name)) }
  }

  private func finish(_ phone: LivePhone, _ claude: FakeClaude) async throws {
    await phone.leave()
    claude.session.removeTab()
    let report = try await claude.session.end()
    #expect(report.input.isEmpty, "the session got input")
  }

  @Test(.timeLimit(.minutes(2)))
  func aPictureATextAMarkdownFileAndAFolderOpenFromTheMessageThatNamesThem() async throws {
    let (claude, outside) = (try await FakeClaude(), try Outside())
    try outside.file("shot.png", try Picture.data(width: 30, height: 20, type: "public.png"))
    try outside.file("notes.txt", Data("some notes".utf8))
    try outside.file("sub/plan.md", Data("# Plan".utf8))
    try claude.write(
      .assistant("Look at `\(outside.path("shot.png"))` and \(outside.path("notes.txt"))."),
      .assistant("The folder is \(outside.path())"),
      .step("t1", "Write", ["file_path": outside.path("sub/plan.md"), "content": "# Plan"]), .result("t1", "Done"))
    let paired = try await PairedPhone.paired()
    let logged = try paired.gateLog.count
    let phone = try LivePhone(paired)
    phone.open(claude.session.tab)

    try await phone.tap(outside.path("shot.png"), in: claude, saying: "Look at")
    guard case .file(.image(let image)) = phone.namedContent?.shown else {
      Issue.record("no picture: \(String(describing: phone.namedContent))")
      return
    }
    #expect(image.width == 30 && image.height == 20)
    phone.goBack()
    try await phone.tap(outside.path("notes.txt"), in: claude, saying: "Look at")
    #expect(phone.namedContent?.shown == .file(.text(FileText("some notes"))))
    phone.goBack()
    try await phone.tap(outside.path("sub/plan.md"), in: claude, saying: "[Write]")
    #expect(phone.namedContent?.shown == .file(.text(FileText("# Plan"))))
    #expect(phone.namedContent?.isFormatted == true)
    phone.goBack()

    try await phone.tap(outside.path(), in: claude, saying: "The folder")
    #expect(phone.namedContent?.shown?.names == ["sub", "notes.txt", "shot.png"])
    guard case .folder(let rows) = phone.namedContent?.shown, let sub = rows.first?.place else { return }
    try await phone.send(named: .pathChanged([sub]))
    guard case .folder(let files) = phone.namedContent?.shown, let plan = files.first?.place else { return }
    try await phone.send(named: .pathChanged([sub, plan]))
    #expect(phone.namedContent?.shown == .file(.text(FileText("# Plan"))))
    phone.goBack()

    let actions = Set(try paired.gateLog.dropFirst(logged).compactMap(\.action).filter { $0.hasPrefix("named") })
    #expect(actions == ["named", "named hello", "named list", "named stat", "named read"])
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func whatIsGoneTooLargeOfNoKindToShowOrNotAllowedSaysSo() async throws {
    let (claude, outside) = (try await FakeClaude(), try Outside())
    try outside.file("app.bin", Data([0, 1, 2, 3]))
    let large = outside.url.appending(path: "movie.mov")
    FileManager.default.createFile(atPath: large.path, contents: nil)
    let handle = try FileHandle(forWritingTo: large)
    try handle.truncate(atOffset: UInt64(FileContent.largestImage) + 1)
    try handle.close()
    let closed = "/private/etc"
    let names = [outside.path("gone.txt"), outside.path("app.bin"), outside.path("movie.mov"), closed]
    try claude.write(.assistant("See " + names.joined(separator: " and ")))
    let phone = try LivePhone(try await .paired())
    phone.open(claude.session.tab)

    try await phone.tap(names[0], in: claude, saying: "See")
    #expect(phone.namedContent?.notice?.text == "There is nothing at this place on the Mac.")
    phone.goBack()
    try await phone.tap(names[1], in: claude, saying: "See")
    #expect(phone.namedContent?.shown == .file(.notShown(size: 4, .neitherTextNorImage)))
    phone.goBack()
    try await phone.tap(names[2], in: claude, saying: "See")
    #expect(phone.namedContent?.shown == .file(.notShown(size: FileContent.largestImage + 1, .tooLarge)))
    phone.goBack()
    try await phone.tap(closed, in: claude, saying: "See")
    #expect(phone.namedContent?.notice?.text == "The Mac doesn't show this to this device.")
    phone.goBack()
    try await phone.tap(outside.path("never-named.txt"), in: claude, saying: "See", isSent: false)
    #expect(phone.namedContent?.notice?.text == "The Mac doesn't show this to this device.")
    phone.goBack()
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func whatIsOpenStaysWhenTheChatGoesOnAndSaysWhenTheConversationIsOver() async throws {
    let (claude, outside) = (try await FakeClaude(), try Outside())
    try outside.file("notes.txt", Data("some notes".utf8))
    try claude.write(.assistant("It is in \(outside.path())"))
    let phone = try LivePhone(try await .paired())
    phone.open(claude.session.tab)
    try await phone.tap(outside.path(), in: claude, saying: "It is in")
    try claude.write(.assistant("And now something else."))
    #expect(await phone.becomes { phone.chatTexts.last == "And now something else." }, "\(phone.chatTexts)")
    #expect(phone.namedContent?.shown?.names == ["sub", "notes.txt"])
    let notes = FilesFeature.Place(path: outside.path("notes.txt"), name: "notes.txt", kind: .file)
    try await phone.send(named: .pathChanged([notes]))
    #expect(phone.namedContent?.shown == .file(.text(FileText("some notes"))))

    try claude.startConversation()
    try claude.write(.user("The second one"))
    #expect(await phone.chats(["> The second one"]), "\(phone.chatTexts)")
    #expect(phone.namedContent?.shown == .file(.text(FileText("some notes"))), "what is open went away")
    try await phone.send(named: .refreshed)
    #expect(phone.namedContent?.notice?.text == "This conversation is over. The tab has another one now.")
    phone.goBack()
    #expect(phone.chatTexts == ["> The second one"])
    try await finish(phone, claude)
  }

  @Test(.timeLimit(.minutes(2)))
  func whenClaudeHasEndedItSaysSo() async throws {
    let (claude, outside) = (try await FakeClaude(), try Outside())
    try outside.file("notes.txt", Data("some notes".utf8))
    try claude.write(.assistant("It is in \(outside.path("notes.txt"))"))
    let phone = try LivePhone(try await .paired())
    phone.open(claude.session.tab)
    try await phone.tap(outside.path("notes.txt"), in: claude, saying: "It is in")
    #expect(phone.namedContent?.shown == .file(.text(FileText("some notes"))))
    try await claude.end()
    let words = "Claude has ended in this tab, so what it named can't be opened."
    try await phone.send(named: .refreshed)
    #expect(phone.namedContent?.notice?.text == words, "on the open channel")
    phone.goBack()
    #expect(await phone.becomes { phone.chat?.status?.text == "Claude has ended." })
    try await phone.tap(outside.path("notes.txt"), in: claude, saying: "It is in")
    #expect(phone.namedContent?.notice?.text == words, "on a new channel")
    phone.goBack()
    try await finish(phone, claude)
  }
}
