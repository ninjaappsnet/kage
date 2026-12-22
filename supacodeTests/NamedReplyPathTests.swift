import Foundation
import Testing

@testable import supacode

/// The path the app puts into a message for the file it shows: read back as Claude's own texts are read, and sent.
@MainActor
@Suite(.serialized)
struct NamedReplyPathTests {
  private static func read(_ text: String) -> [String] { ClaudeConversationNamesTests.paths(text) }

  private static func isRead(_ text: String, as path: String) -> Bool {
    let read = read(text)
    return read.count == 1 && read[0].utf8.elementsEqual(path.utf8)
  }

  @Test(
    arguments: [
      "/tmp/a.png", "/Users/ada/app/Sources/a.swift", "/tmp/bild-äöü.png", "/tmp/日本.txt", "/tmp/e\u{301}te\u{301}.md",
      "/tmp/f(1).png", "/tmp/a@2x.png", "/tmp/out", "/tmp/a\\b.md", "/tmp/a#b.md",
    ])
  func aPathIsPutInAsItIs(_ path: String) {
    #expect(DevicePathInText.written(path) == path)
    expectReadBack(path)
  }

  @Test(
    arguments: [
      "/tmp/my pic.png", "/tmp/My Folder", "/tmp/Bild äöü 日本.png", "/tmp/Shot at 3.04\u{202F}PM.png", "/tmp/Acme Inc.",
      "/tmp/Tom's.png", "/tmp/Tom's own.png", "/tmp/図（1）.png", "/tmp/a、b.png", "/tmp/a (1", "/tmp/a)b.png",
      "/tmp/a\"b.png", "/tmp/end.", "/tmp/wow!", "/tmp/a\\!b.md", "/tmp/My Project/Makefile",
    ])
  func aPathThatWouldEndEarlyIsPutInAsCode(_ path: String) {
    #expect(DevicePathInText.written(path) == "`\(path)`")
    #expect(!Self.isRead(path + " ", as: path), "it could have stayed plain")
    expectReadBack(path)
  }

  private func expectReadBack(_ path: String) {
    let written = DevicePathInText.written(path) ?? ""
    for text in [written, "\(written) ", "The \(written) here", "In \(written) and more.", "one\n\(written) \ntwo"] {
      #expect(Self.isRead(text, as: path), "\(text): \(Self.read(text))")
    }
  }

  @Test(
    arguments: [
      "/tmp/a`b.png", "/tmp/a b`c.png", "/tmp/a\nb.png", "/tmp/a\rb.png", "/tmp/*.png", "/tmp/a<b.md", "/tmp/a>b.md",
      "/tmp/a|b", "/tmp/{a}.md", "/tmp/a.md:12", "/tmp/a b.md:12", "/tmp/a.md:12-20", "/tmp/a.md#L12",
      "/tmp/a b.md#L12",
      "/tmp/plan -final.md", "/tmp/a /b.md", "/tmp/Tom & Jerry.png", "/tmp/a 'b'.md", "/tmp/a\\ b.md", "/tmp/a ",
      "/tmp/\u{202E}a/b", "/tmp/.../a", "/tmp", "relative/a.md", "~/a.md", "",
    ])
  func aPathNoSpellingGivesBackIsNotPutIn(_ path: String) {
    #expect(DevicePathInText.written(path) == nil)
    #expect(DevicePathInText.inserted(path, after: "") == nil)
    for spelling in [path, "`\(path)`"] {
      #expect(!Self.isRead(spelling + " ", as: path), "\(spelling) would have done")
    }
  }

  @Test func whateverAFileIsCalledItsPathIsReadBackExactlyOrNoSpellingGivesItBack() {
    var random = SeededGenerator(state: 20_261_222)
    let usual = [
      "a", "Z", "9", " ", ".", "-", "_", "(", ")", "é", "e\u{301}", "日", "👩‍👩‍👧", "&", ",", "'", "+", "\u{202F}", "~", "%",
      "#", "[", "]", "=", "$", "!", "?", ";", "、", "“", ".md", "@",
    ]
    let odd = ["\"", "\\", "*", "<", "{", "|", ":", "`", "\n", "\u{202E}", ":12", "#L1", "..."]
    var putIn = 0
    for number in 0..<20_000 {
      let letters = number.isMultiple(of: 2) ? usual : usual + odd
      let parts = (0..<Int.random(in: 2...4, using: &random)).map { _ in
        (0..<Int.random(in: 1...6, using: &random)).map { _ in letters.randomElement(using: &random) ?? "" }.joined()
      }
      guard !parts.contains(where: { [".", ".."].contains($0) }) else { continue }
      let path = "/" + parts.joined(separator: "/")
      guard let text = DevicePathInText.inserted(path, after: "see") else {
        #expect(!Self.isRead(path + " ", as: path) && !Self.isRead("`\(path)` ", as: path), "\(path.debugDescription)")
        continue
      }
      putIn += 1
      #expect(Self.isRead("see" + text, as: path), "\(path.debugDescription): \(Self.read("see" + text))")
      #expect(Self.isRead("see" + text + "please", as: path), "\(path.debugDescription)")
    }
    #expect(putIn > 5_000, "only \(putIn) of 20,000 could be put in")
  }

  @Test func whatGoesInStandsApartOnlyFromWhatNoPathCanFollow() {
    for (path, written) in [("/tmp/a.png", "/tmp/a.png"), ("/tmp/my pic.png", "`/tmp/my pic.png`")] {
      for before in ["", "look at ", "look\n", "(", "日本"] {
        #expect(DevicePathInText.inserted(path, after: before) == written + " ", "\(before.debugDescription)")
      }
      for before in ["look at", "@", "\\", "/", "~", "x_", "9"] {
        #expect(DevicePathInText.inserted(path, after: before) == " " + written + " ", "\(before.debugDescription)")
      }
    }
    #expect(DevicePathInText.inserted("/tmp/my pic.png", after: "`code`") == " `/tmp/my pic.png` ")
    #expect(DevicePathInText.inserted("/tmp/a_", after: " _") == " /tmp/a_ ")
    for path in ["/tmp/x,", "(/tmp/日", "~/é/a:", "/tmp/a=", "/tmp/b("] {
      #expect(DevicePathInText.inserted("/tmp/a.png", after: path) == " /tmp/a.png ", "\(path) would go on")
    }
  }

  @Test(
    arguments: [
      "Look at this", "see `code` and (this)", "a_b _c_ \"q\" it's", "über日本、x", "http://x.y/z ok", "one\n\n- two\n",
      "back\\slash \\(", "/tmp/other.png too", "~/x and ~y", "/tmp/x,y (~/日本: a=/tmp/é(1)", "**bold** <b>",
      "a: b, c; d!", "e\u{301}👩‍👩‍👧 end",
      "@name #1 $x",
    ],
    ["/tmp/a.png", "/tmp/my pic.png", "/tmp/日本 é.md", "/tmp/end.", "/tmp/a_"])
  func whereverTheCursorIsThePathIsReadBackAndNoOther(_ draft: String, _ path: String) throws {
    for cursor in draft.indices + [draft.endIndex] {
      let (before, after) = (String(draft[..<cursor]), String(draft[cursor...]))
      let isInTheirCode = !before.count { $0 == "`" }.isMultiple(of: 2)
      guard !isInTheirCode else { continue }
      let text = before + (try #require(DevicePathInText.inserted(path, after: before))) + after
      let own = Set(Self.read(before + "  " + after))
      #expect(Set(Self.read(text)) == own.union([path]), "\(text.debugDescription): \(Self.read(text))")
    }
  }

  @Test(
    .timeLimit(.minutes(3)), arguments: ["", "Look at ", "one\ntwo ", String(repeating: "word ", count: 160)],
    ["", "is wrong, see its left side"])
  func aMessageWithThePathOfAPictureIsSentByOneTapAndTheWordsKeepIt(_ before: String, _ after: String) async throws {
    try await DeviceGateSayTests().talk { (claude, channel) async throws in
      for name in ["a.png", "my picture.PNG", "wört 日本.jpeg", "Shot at 3.04\u{202F}PM.png", "Tom's.gif"] {
        let path = try Self.picture(name, in: claude.host)
        let message = before + (try #require(DevicePathInText.inserted(path, after: before))) + after
        #expect(try await channel.say(message) == "typedAndReturned", "\(name)")
        #expect(try await claude.host.eventually { claude.messages.count == 1 })
        let words = message.trimmingCharacters(in: .whitespaces)
        #expect(claude.messages.map { $0.trimmingCharacters(in: .whitespaces) } == [words])
        #expect(claude.commands.isEmpty)
        claude.forgetMessages()
      }
    }
  }

  private static func picture(_ name: String, in host: DeviceGateHost) throws -> String {
    let file = host.root.appending(path: name)
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
    return file.path(percentEncoded: false)
  }
}
