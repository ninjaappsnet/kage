import ComposableArchitecture
import Foundation
import Testing

@testable import KageMobileKit

/// The files a message of Claude names: what the device asks for, and how they open over the chat.
@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct NamedFilesTests {
  static let folder = DeviceNamedFile(conversation: "c:1", entry: "20.1", path: "/tmp/out")

  private func sent(_ request: MacFilesRequest, _ file: DeviceNamedFile = folder) throws -> DeviceNamedFilesRequest {
    let line = try request.line(id: 3, of: .named(session: "s", file))
    #expect(line.last == MacFilesChannel.lineEnd)
    return try RemoteFileWire.decode(DeviceNamedFilesRequest.self, from: line.dropLast())
  }

  @Test
  func everyRequestSaysWhichMessageNamesThePlaceAndOnlyWhatIsBelowItApartFromThat() throws {
    var below = Self.folder
    below.below = "sub/a b.txt"
    #expect(try sent(.hello) == .hello(id: 3))
    #expect(try sent(.stat(path: "/tmp/out")) == .stat(id: 3, Self.folder))
    #expect(
      try sent(.list(folder: "/tmp/out", showsHidden: true)) == .list(id: 3, Self.folder, showHidden: true))
    #expect(try sent(.stat(path: "/tmp/out/sub/a b.txt")) == .stat(id: 3, below))
    #expect(try sent(.read(file: "/tmp/out/sub/a b.txt", largest: 9)) == .read(id: 3, below, maxBytes: 9))
  }

  @Test
  func pathsAreTakenApartByteForByte() throws {
    var file = Self.folder
    file.path = "/tmp/o\u{308}"
    let accent = "/tmp/o\u{308}/\u{301}x"
    #expect(try sent(.stat(path: accent), file).below?.unicodeScalars.elementsEqual("\u{301}x".unicodeScalars) == true)
    #expect(try sent(.stat(path: accent), file).named?.utf8.elementsEqual(file.path.utf8) == true)
    #expect(throws: (any Error).self) { try sent(.stat(path: "/tmp/\u{F6}"), file) }
  }

  @Test(arguments: ["/tmp/outside", "/tmp", "/etc/hosts", "/tmp/out/"])
  func aPathThatIsNotInTheNamedPlaceIsNeverSent(path: String) {
    #expect(throws: (any Error).self) { try sent(.stat(path: path)) }
  }

  @Test
  func theNamedChannelIsAskedForInOnePlaceAndCanOnlyLook() throws {
    let sources = try AppSources.all()
    for word in ["DeviceNamedFilesRequest", "DeviceGateRequest.named"] {
      let uses = sources.filter { $0.value.contains(word) }.keys
      #expect(Set(uses) == ["MacFiles.swift"], "\(word) is in \(uses)")
    }
    let writes = [
      "UserDefaults", "FileManager", ".write(to:", "FileHandle(forWriting", "createFile", "NSTemporaryDirectory",
    ]
    for word in writes {
      let uses = sources.filter { $0.value.contains(word) }.keys
      #expect(uses.isEmpty, "\(word) is in \(uses)")
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func whatOneSessionNamesSharesAChannelThatClosesWhenNobodyUsesIt() async throws {
    let gate = try ScriptedGate()
    let link = try await gate.openLink(
      running: """
        echo "$SSH_ORIGINAL_COMMAND" >> \(gate.channels.path)
        while read -r line; do
          echo "$line" >> \(gate.received.path)
          case $line in
          *hello*) echo '{"id":0,"ok":true,"result":{"protocolVersion":1}}' ;;
          *) id=$(echo "$line" | sed 's/.*"id":\\([0-9]*\\).*/\\1/')
            echo '{"id":'$id',"ok":true,"result":{"kind":"file","size":'$id',"mtime":0}}' ;;
          esac
        done
        : > \(gate.left.path)
        """)
    do {
      var other = Self.folder
      other.entry = "40.0"
      let (first, second) = (link.named("supa-a", Self.folder), link.named("supa-a", other))
      #expect(try await first.stat("/tmp/out").size == 1)
      #expect(try await second.stat("/tmp/out/x").size == 2)
      #expect(try await link.files().stat("/app").size == 1)
      #expect(try await link.named("supa-b", Self.folder).stat("/tmp/out").size == 1)
    }
    #expect(await gate.exists(gate.left, within: 5), "the channels stayed open")
    let commands = try String(contentsOf: gate.channels, encoding: .utf8).split(separator: "\n")
    #expect(commands == ["kage1 named supa-a", "kage1 files", "kage1 named supa-b"])
    let entries = try String(contentsOf: gate.received, encoding: .utf8).split(separator: "\n")
      .compactMap { try RemoteFileWire.decode(DeviceNamedFilesRequest.self, from: Data($0.utf8)).entry }
    #expect(entries == ["20.1", "40.0", "20.1"])
    await link.close()
  }

  @Test
  func everyLineCarriesWhatTheMacSaysItNamesAndAStepKeepsItWhenItsResultComes() {
    var talk = ChatPages(rows: [
      .assistant(text: "Look"), .step(toolUseID: "t1", name: "Write", summary: "/tmp/out/b.md"),
      .assistant(text: "Nothing"), .result(toolUseID: "t1", isError: false, isHidden: false),
      .assistant(text: "/tmp/out/not-sent.md"),
    ])
    talk.names = [1: ["/tmp/out", "/tmp/out/a.png"], 2: ["/tmp/out/b.md"]]
    var rows = ChatRows(talk.page(1...3))
    let expected = [["/tmp/out", "/tmp/out/a.png"], ["/tmp/out/b.md"], []]
    #expect(rows.lines.map { $0.files.map(\.path) } == expected)
    let isJoined = rows.added(talk.page(4...5))
    #expect(isJoined)
    #expect(rows.lines.map { $0.files.map(\.path) } == expected + [[]])
    #expect(rows.lines[0].files.map(\.text) == expected[0])
  }

  @Test
  func tappingANameOpensItOverTheChatOfItsTabAndAsksThatSession() async {
    let phone = await NamedPhone("/tmp/out")
    #expect(phone.named != nil)
    #expect(phone.state.files == nil)
    #expect(
      phone.scripted.named == [
        .init(
          session: MacSnapshot.session(MacSnapshot.firstTab),
          file: DeviceNamedFile(conversation: "first", entry: "0.0", path: "/tmp/out"))
      ])
    #expect(phone.state.openTab?.tab == MacSnapshot.firstTab)
    #expect(phone.scripted.allChats.count == 1, "the chat is opened again")
  }

  @Test
  func whatIsOpenClosesWithItsTabAndWithItsMac() async {
    let phone = await NamedPhone("/tmp/out")
    #expect(phone.named != nil)
    await phone.send(.tabOpened(.init(mac: phone.mac.id, tab: MacSnapshot.secondTab)))
    #expect(phone.named == nil, "a file of one tab's chat shows over another")
    await phone.tap("/tmp/out")
    #expect(phone.named == nil, "a late tap opens a file over another tab's chat")

    let other = await NamedPhone("/tmp/out")
    #expect(other.named != nil)
    await other.send(.forgetTapped(other.mac.id))
    await other.waitForAlerts()
    #expect(other.state.alert != nil, "the question doesn't show over the file")
    await other.send(.alert(.presented(.forgetConfirmed(other.mac.id))))
    #expect(other.named == nil)
  }

  @Test
  func aFileGoesByItsNameAndTheFolderClaudeWroteOrElseTheOneItIsIn() {
    let shown = [
      ("docs/plan.md", "/Users/me/app/docs/plan.md"), ("plan.md", "/Users/me/app/plan.md"),
      ("~/Downloads/a.png", "/Users/me/Downloads/a.png"), ("/tmp/out/", "/tmp/out"),
      ("../notes/x.txt", "/Users/me/notes/x.txt"), ("file:///tmp/shots/b.jpg", "/tmp/shots/b.jpg"),
      ("/tmp/two\nlines", "/tmp/two\nlines"),
    ].map { ChatFile(text: $0, path: $1) }
    #expect(shown.map(\.name) == ["plan.md", "plan.md", "a.png", "out", "x.txt", "b.jpg", "two␊lines"])
    #expect(shown.map(\.folder) == ["docs", "app", "~/Downloads", "/tmp", "notes", "shots", "/tmp"])
    #expect(
      shown.map(\.symbol) == ["doc.richtext", "doc.richtext", "photo", "folder", "doc.text", "photo", "doc"])
  }
}
