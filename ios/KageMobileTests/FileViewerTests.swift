import ComposableArchitecture
import CoreGraphics
import Foundation
import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

@MainActor
@Suite(.serialized, .onMainSerialExecutor)
struct FileViewerTests {
  private static let largestText = 2 << 20
  private static let tail = String(repeating: " and more", count: 12)
  private static let largestImage = 20 << 20

  @Test(.timeLimit(.minutes(2)))
  func aTextFileOnTheMacShowsItsFullContentWithLineNumbers() async throws {
    let phone = BrowsingPhone(try await .paired())
    let folder = try ProjectFolder(phone.paired.bench)
    let source = (1...3_000).map { "\($0)\tlet naïve = \"🚀\" // 行" }.joined(separator: "\n") + "\n"
    try folder.file("code.swift", Data(source.utf8))
    try await phone.browse(folder)
    try await phone.open("code.swift")
    let text = try #require(phone.content?.text)
    #expect(text.text == source)
    #expect(text.lineCount == 3_000)
    #expect(text.rows.map(\.line) == Array(1...3_000))
    #expect(text.rows.allSatisfy { text[$0].hasPrefix("\($0.line)\t") })
  }

  @Test(.timeLimit(.minutes(2)))
  func textIsShownUpToTwoMegabytesAndNotAboveWhileAnImageStillIs() async throws {
    let phone = BrowsingPhone(try await .paired())
    let folder = try ProjectFolder(phone.paired.bench)
    let line = Data("0123456789abcde\n".utf8)
    let full = Data(repeatElement(line, count: Self.largestText / line.count).joined())
    try folder.file("at limit", full)
    try folder.file("above", full + Data("x".utf8))
    try folder.file("image at", try Picture.png(width: 30, height: 20, bytes: Self.largestText))
    try folder.file("image above", try Picture.png(width: 30, height: 20, bytes: Self.largestText + 1))
    try await phone.browse(folder)

    try await phone.open("at limit")
    #expect(phone.content?.text?.text.utf8.count == Self.largestText)
    #expect(phone.content?.text?.lineCount == Self.largestText / line.count)
    try await phone.back()
    try await phone.open("above")
    #expect(phone.content?.shown == .file(.notShown(size: Int64(Self.largestText) + 1, .tooLongText)))
    try await phone.back()
    for name in ["image at", "image above"] {
      try await phone.open(name)
      #expect(phone.content?.image?.width == 30, "\(name)")
      try await phone.back()
    }
  }

  @Test(.timeLimit(.minutes(3)))
  func anImageIsShownUpToTwentyMegabytesAndALargerFileIsNeverAskedFor() async throws {
    let phone = BrowsingPhone(try await .paired())
    let folder = try ProjectFolder(phone.paired.bench)
    try folder.file("photo", try Picture.png(width: 400, height: 300, bytes: Self.largestImage))
    try folder.file("larger", try Picture.png(width: 400, height: 300, bytes: Self.largestImage + 1))
    try await phone.browse(folder)
    try await phone.open("photo")
    #expect(phone.content?.image?.width == 400)
    #expect(phone.content?.image?.height == 300)
    try await phone.back()
    try await phone.open("larger")
    #expect(phone.content?.shown == .file(.notShown(size: Int64(Self.largestImage) + 1, .tooLarge)))
    #expect(try phone.paired.gateActions(on: folder.path("photo")) == ["files stat", "files read"])
    #expect(try phone.paired.gateActions(on: folder.path("larger")) == ["files stat"])
  }

  @Test(arguments: [(0, 2), (2 << 20, 2), ((2 << 20) + 1, 20), (20 << 20, 20)])
  func noMoreIsAskedForThanTheLimitThatApplies(size: Int, megabytes: Int64) async throws {
    let asked = LockIsolated<[Int64]>([])
    let files = Self.files(size: Int64(size)) { largest in
      asked.withValue { $0.append(largest) }
      return RemoteFileReadResult(data: Data("ok".utf8), size: 2, mtime: 0)
    }
    #expect(try await FileContent.load("/a", from: files) == .text(FileText("ok")))
    #expect(asked.value == [megabytes << 20])
  }

  @Test
  func aFileThatBecameAFolderIsNotRead() async {
    let asked = LockIsolated(false)
    var files = Self.files(size: 10) { _ in
      asked.setValue(true)
      return RemoteFileReadResult(data: Data(), size: 0, mtime: 0)
    }
    files.stat = { _ in RemoteFileStatResult(kind: .dir, size: 10, mtime: 0) }
    await #expect(throws: RemoteFileError.self) { try await FileContent.load("/a", from: files) }
    #expect(!asked.value)
  }

  @Test
  func aFileThatGrewAfterItsSizeWasAskedIsReadWithTheNextLimitOrNotAtAll() async throws {
    let asked = LockIsolated<[Int64]>([])
    let grown = LockIsolated<Int64>(3 << 20)
    let files = Self.files(size: 10) { largest in
      asked.withValue { $0.append(largest) }
      guard grown.value <= largest else {
        throw RemoteFileError(code: .tooLarge, message: "", size: grown.value)
      }
      return RemoteFileReadResult(data: Data("ok".utf8), size: 2, mtime: 0)
    }
    #expect(try await FileContent.load("/a", from: files) == .text(FileText("ok")))
    #expect(asked.value == [2 << 20, 20 << 20])
    grown.setValue(21 << 20)
    #expect(try await FileContent.load("/a", from: files) == .notShown(size: 21 << 20, .tooLarge))
    #expect(asked.value == [2 << 20, 20 << 20, 2 << 20])
  }

  @Test(
    arguments: [
      ("", []), ("a", ["a"]), ("a\n", ["a"]), ("a\n\n", ["a", ""]), ("\n", [""]), ("a\r\nb\r\n", ["a", "b"]),
      ("a\rb", ["a", "b"]), ("a\n\rb", ["a", "", "b"]), ("a\u{2028}b", ["a\u{2028}b"]),
      ("\t e\u{301}", ["\t e\u{301}"]),
    ])
  func everyLineHasOneNumber(source: String, lines: [String]) {
    let text = FileText(source)
    #expect(text.rows.map { String(text[$0]) } == lines)
    #expect(text.rows.map(\.line) == Array(lines.indices.map { $0 + 1 }))
    #expect(text.lineCount == lines.count)
  }

  @Test
  func aVeryLongLineIsCutIntoRowsBetweenCharactersAndKeepsOneNumber() {
    let family = "👨‍👩‍👧‍👦"
    let source = "short\na" + String(repeating: family, count: 5_000) + "\nend"
    let text = FileText(source)
    #expect(text.lineCount == 3)
    let long = text.rows.filter { $0.line == 2 }
    #expect(long.count > 50)
    #expect(long.map(\.isContinued) == [false] + Array(repeating: true, count: long.count - 1))
    #expect(
      long.allSatisfy {
        text[$0].utf8.count <= FileText.longestRow && text[$0].allSatisfy { String($0) == family || $0 == "a" }
      })
    #expect(long.map { String(text[$0]) }.joined() == "a" + String(repeating: family, count: 5_000))

    let oneCharacter = "e" + String(repeating: "\u{301}", count: 4_000)
    let cut = FileText(oneCharacter)
    #expect(cut.rows.map { cut[$0].utf8.count }.reduce(0, +) == oneCharacter.utf8.count)
    #expect(cut.rows.count > 1)
  }

  @Test
  func aLineThatDoesNotFitGoesOnAtTheEdgeAndNotAtItsLastSpace() {
    let label = CodeLabel.make()
    label.text = String(repeating: "x", count: 40)
    let forty = label.sizeThatFits(CGSize(width: 10_000, height: 10_000))
    label.text =
      String(repeating: " ", count: 20) + String(repeating: "a", count: 25) + " " + String(repeating: "b", count: 25)
    let wrapped = label.sizeThatFits(CGSize(width: forty.width + 1, height: 10_000))
    #expect((wrapped.height / forty.height).rounded() == 2)
  }

  @Test
  func twoMegabytesOnOneLineOrInEmptyLinesAreCutUpQuickly() {
    let clock = ContinuousClock()
    let took = clock.measure {
      #expect(FileText(String(repeating: "x", count: Self.largestText)).rows.count == 1_049)
      #expect(FileText(String(repeating: "\n", count: Self.largestText)).lineCount == Self.largestText)
    }
    #expect(took < .seconds(10))
  }

  @Test
  func textIsUTF8OrUTF16WithAMarkAndNothingElse() {
    let words = "naïve 🚀\nline"
    let units = Array(words.utf16)
    let little = Data([0xFF, 0xFE]) + units.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
    let big = Data([0xFE, 0xFF]) + units.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    for data in [Data(words.utf8), Data([0xEF, 0xBB, 0xBF]) + Data(words.utf8), little, big] {
      #expect(FileContent(data) == .text(FileText(words)))
    }
    #expect(FileContent(Data()) == .text(FileText("")))
    let others: [Data] = [
      Data("a\0b".utf8), Data([0x61, 0xFF, 0x62]), Data([0xE9, 0x74]), little.dropLast(),
      Data([0xFF, 0xFE, 0x00, 0xD8]),
      Data([0xFF, 0xFE, 0, 0]), Data(words.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }),
      Data("%PDF-1.7\n".utf8) + Data([0, 1, 2, 0xFF]),
    ]
    for data in others {
      #expect(FileContent(data) == .notShown(size: Int64(data.count), .neitherTextNorImage), "\(Array(data.prefix(8)))")
    }
  }

  @Test
  func anImageIsKnownByItsContentAndDecodedNoLargerThanAScreenNeeds() throws {
    for type in ["public.png", "public.jpeg", "com.compuserve.gif", "public.heic", "public.tiff"] {
      let content = FileContent(try Picture.data(width: 60, height: 40, type: type))
      guard case .image(let image) = content else {
        Issue.record("\(type): \(content)")
        continue
      }
      #expect(image.width == 60 && image.height == 40)
      #expect(image.picture.width == 60 && image.picture.height == 40)
    }
    guard case .image(let wide) = FileContent(try Picture.data(width: 6_000, height: 1_500, type: "public.jpeg")) else {
      Issue.record("no image")
      return
    }
    #expect(wide.width == 6_000)
    #expect(wide.picture.width == 4_096 && wide.picture.height == 1_024)
  }

  @Test
  func anImageWithAFewBytesAndFarTooManyPixelsIsNotDecoded() throws {
    let bomb = try Picture.blackPNG(width: 20_000, height: 20_000, bitsPerPixel: 1)
    #expect(bomb.count < 100_000)
    #expect(
      FileContent(bomb) == .notShown(size: Int64(bomb.count), .tooManyPixels(width: 20_000, height: 20_000)))
    let deep = try Picture.blackPNG(width: 9_000, height: 9_000, bitsPerPixel: 48)
    #expect(FileContent(deep) == .notShown(size: Int64(deep.count), .tooManyPixels(width: 9_000, height: 9_000)))
    guard case .image(let largest) = FileContent(try Picture.blackPNG(width: 12_000, height: 10_000, bitsPerPixel: 1))
    else {
      Issue.record("an image at the limit isn't shown")
      return
    }
    #expect(largest.picture.width == 4_096)
  }

  @Test
  func anImageIsMeasuredByWhatItsPixelsTakeDecoded() throws {
    for (side, isGray, isShown) in [(5_500, false, false), (5_400, false, true), (10_000, true, true)] {
      let data = try Picture.floatTIFF(side: side, isGray: isGray)
      let content = FileContent(data)
      if isShown {
        guard case .image = content else {
          Issue.record("\(side) wide, gray \(isGray): \(content)")
          continue
        }
      } else {
        #expect(content == .notShown(size: Int64(data.count), .tooManyPixels(width: side, height: side)))
      }
    }
  }

  @Test(.timeLimit(.minutes(1)))
  func theViewOfAFileThatCannotBeShownSaysItsSizeAndWhy() async throws {
    let app = try AppWithMac()
    #expect(await app.connects())
    let files = app.mac.files
    app.browseFiles()
    try #require(await app.window.becomes { files.asks.count == 1 })
    files.list(0, "movie.mov")
    let movie = FilesFeature.Place(path: "/app/movie.mov", name: "movie.mov", kind: .file)
    app.send(.projects(.files(.presented(.pathChanged([movie])))))
    try #require(await app.window.becomes { files.asks.count == 2 })
    files.answer(1, .success(.info(RemoteFileStatResult(kind: .file, size: 30_000_000, mtime: 0))))
    let reader = AccessibilityClient(app.window)
    for words in ["30 MB", "Files over 20 MB can't be shown."] {
      #expect(await reader.finds(where: { $0.contains(words) }) != nil, "\(words) isn't in \(reader.labels)")
    }
  }

  @Test
  func whatCannotBeShownSaysItsSizeAndWhy() {
    #expect(FileContent.Reason.title(size: 3_000_000) == Int64(3_000_000).formatted(.byteCount(style: .file)))
    #expect(FileContent.Reason.neitherTextNorImage.message == "Only text and images can be shown.")
    #expect(FileContent.Reason.tooManyPixels(width: 5, height: 6).message == "An image of 5 × 6 pixels can't be shown.")
    #expect(FileContent.Reason.tooLarge.message == "Files over 20 MB can't be shown.")
    #expect(FileContent.Reason.tooLongText.message == "Text over 2 MB can't be shown.")
  }

  @Test
  func everyLineIsDrawnBesideItsNumberAlsoAfterOnesThatWrapOrGoOnInAnotherRow() async throws {
    let wrapping = String(repeating: "wraps ", count: 40)
    let veryLong = String(repeating: "x", count: FileText.longestRow + 10)
    let text = FileText(["first", wrapping, "third", veryLong, "fifth", "", "seventh"].joined(separator: "\n"))
    let window = try ShownWindow(FileTextView(text: text), size: CGSize(width: 402, height: 1_600))
    #expect(await window.becomes { DrawnLine.all(in: window).count == 8 })
    let drawn = DrawnLine.all(in: window)
    #expect(
      drawn.map(\.text) == [
        "first", wrapping, "third", String(veryLong.prefix(FileText.longestRow)), String(repeating: "x", count: 10),
        "fifth", " ", "seventh",
      ])
    #expect(drawn.map(\.number) == ["1", "2", "3", "4", nil, "5", "6", "7"])
    #expect(drawn[1].height > drawn[0].height * 2, "the second line doesn't wrap")
  }

  @Test(.timeLimit(.minutes(2)))
  func aLongFileIsDrawnLazilyAndItsEndIsReachedInUnderHalfASecond() async throws {
    let lines = 400_000
    let text = FileText((1...lines).map { "line \($0)\($0 % 10 == 5 ? Self.tail : "")\n" }.joined())
    let window = try ShownWindow(FileTextView(text: text).refreshable {})
    #expect(await window.becomes { DrawnLine.all(in: window).first?.text == "line 1" })
    let labels = { window.window.all(UILabel.self).count }
    #expect(labels() < 600)
    let scroll = try #require(window.first(UIScrollView.self))
    #expect(scroll.contentSize.height > CGFloat(lines) * 10)
    #expect(scroll.refreshControl != nil, "pulling down doesn't refresh")

    let line = { DrawnLine.all(in: window).last.flatMap(\.number).flatMap(Int.init) ?? 0 }
    for (jump, reached) in [(1, lines - 1_000), (2, lines)] {
      let began = ContinuousClock.now
      scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
      #expect(await window.becomes { line() >= reached }, "jump \(jump) ends at line \(line())")
      let took = ContinuousClock.now - began
      #expect(took < .milliseconds(500), "jump \(jump)")
      #expect(labels() < 600)
    }
  }

  @Test
  func anImageFitsItsViewAndZooms() throws {
    guard case .image(let image) = FileContent(try Picture.data(width: 800, height: 400, type: "public.png")) else {
      Issue.record("no image")
      return
    }
    let view = ImageScrollView()
    view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
    view.show(image, label: "a.png")
    view.layoutIfNeeded()
    let picture = try #require(view.viewForZooming(in: view))
    #expect(picture.frame == CGRect(x: 0, y: 200, width: 400, height: 200))
    #expect(picture.accessibilityLabel == "a.png")
    #expect(view.maximumZoomScale >= 4)
    view.setZoomScale(4, animated: false)
    view.layoutIfNeeded()
    #expect(picture.frame.size == CGSize(width: 1_600, height: 800))
    #expect(view.contentSize.width == 1_600)
    view.frame.size = CGSize(width: 600, height: 400)
    view.layoutIfNeeded()
    #expect(picture.frame == CGRect(x: 0, y: 50, width: 600, height: 300))
  }

  private static func files(
    size: Int64, read: @escaping @Sendable (Int64) throws -> RemoteFileReadResult
  ) -> MacFiles {
    MacFiles(
      list: { _, _ in [] }, stat: { _ in RemoteFileStatResult(kind: .file, size: size, mtime: 0) },
      read: { try read($1) })
  }
}

extension FilePageContent {
  fileprivate var text: FileText? {
    guard case .file(.text(let text)) = shown else { return nil }
    return text
  }

  fileprivate var image: FileImage? {
    guard case .file(.image(let image)) = shown else { return nil }
    return image
  }
}

@MainActor
private struct DrawnLine: Equatable {
  var number: String?
  var text: String
  var height: CGFloat = 0

  init(line: Int) { (number, text) = (String(line), "line \(line)") }

  private init(_ label: UILabel, numbers: [LineNumberLabel]) {
    let frame = label.frameInWindow
    number = numbers.first { abs($0.frameInWindow.minY - frame.minY) < 1 }?.text
    text = label.text ?? ""
    height = frame.height
  }

  nonisolated static func == (first: Self, second: Self) -> Bool {
    first.number == second.number && first.text == second.text
  }

  static func all(in window: ShownWindow) -> [DrawnLine] {
    let labels = window.window.all(UILabel.self).filter { window.window.bounds.intersects($0.frameInWindow) }
    let numbers = labels.compactMap { $0 as? LineNumberLabel }
    return labels.filter { !($0 is LineNumberLabel) }
      .sorted { $0.frameInWindow.minY < $1.frameInWindow.minY }
      .map { DrawnLine($0, numbers: numbers) }
  }
}
