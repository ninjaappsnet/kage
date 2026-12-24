import Testing
import UIKit

@testable import KageMobileKit

extension FileBrowsingTests {
  @Test(.timeLimit(.minutes(2)))
  func doneClosesTheBrowserFromAFolderOpenedInAnotherOne() async throws {
    let app = try AppWithMac()
    #expect(await app.connects())
    let files = app.mac.files
    app.browseFiles()
    #expect(await app.window.becomes { files.asks.count == 1 })
    files.answer(0, .success(.entries([.folder("Sources")])))
    app.send(
      .projects(
        .files(
          .presented(.pathChanged([FilesFeature.Place(path: "/app/Sources", name: "Sources", kind: .folder)])))))
    #expect(await app.window.becomes { files.asks.count == 2 })
    files.list(1, "Main.swift")
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds("Main.swift, 1 byte") != nil, "\(reader.labels)")

    #expect(try #require(await reader.finds("Done")).accessibilityActivate())
    #expect(
      await app.window.becomes { app.state.projects.files == nil },
      "Done leaves the browser open at \(String(describing: app.state.projects.files?.path))")
    #expect(await app.window.becomes { app.window.window.rootViewController?.presentedViewController == nil })
  }

  @Test(.timeLimit(.minutes(2)))
  func tappingOpensAFolderInAFolderAndAFileInIt() async throws {
    let app = try AppWithMac()
    #expect(await app.connects())
    let files = app.mac.files
    let reader = AccessibilityClient(app.window)
    app.browseFiles()
    try #require(await app.window.becomes { files.asks.count == 1 })
    files.answer(0, .success(.entries([.folder("Sources")])))

    for (number, folder, inside) in [
      (1, "Sources", RemoteFileListResult.Entry.folder("Views")), (2, "Views", .file("Row.swift")),
    ] {
      try #require(try await Self.row(folder, reader).accessibilityActivate(), "\(reader.labels)")
      try #require(await app.window.becomes { files.asks.count == number + 1 }, "\(folder) doesn't open")
      files.answer(number, .success(.entries([inside])))
    }
    #expect(files.asks.last == .list("/app/Sources/Views", showsHidden: false))
    let file = try await Self.row("Row.swift", reader)
    #expect(try Self.title(app) == "Views")

    #expect(file.accessibilityActivate())
    try #require(await app.window.becomes { files.asks.count == 4 }, "tapping a file doesn't open it")
    #expect(files.asks.last == .stat("/app/Sources/Views/Row.swift"))
    files.answer(3, .success(.info(RemoteFileStatResult(kind: .file, size: 9, mtime: 0))))
    try #require(await app.window.becomes { files.asks.count == 5 })
    files.answer(4, .success(.contents(Data("the row\n".utf8))))
    #expect(await reader.finds("the row") != nil, "\(reader.labels)")
    #expect(try Self.title(app) == "Row.swift")
    #expect(!reader.labels.contains("1"), "a line number is read out: \(reader.labels)")
  }

  @Test(.timeLimit(.minutes(1)))
  func aFolderWithHundredsOfEntriesShowsItsLastOne() async throws {
    let app = try AppWithMac()
    #expect(await app.connects())
    let files = app.mac.files
    app.browseFiles()
    try #require(await app.window.becomes { files.asks.count == 1 })
    files.answer(0, .success(.entries((1...600).map { .file("file \($0)") })))
    let reader = AccessibilityClient(app.window)
    #expect(await reader.finds("file 1, 1 byte") != nil, "\(reader.labels)")
    let list = try #require(app.window.window.all(UICollectionView.self).last)
    #expect(
      await app.window.becomes {
        list.setContentOffset(CGPoint(x: 0, y: list.contentSize.height - list.bounds.height), animated: false)
        return reader.element("file 600, 1 byte") != nil
      }, "\(reader.labels.suffix(5))")
  }

  @Test(
    .timeLimit(.minutes(1)),
    arguments: zip(["main", "Files of main", "New Tab in main", "New Conversation in main"], [1.0, 1, 1, 2]))
  func theNameAndButtonsOfAWorktreeAreBrokenOnlyBetweenWordsAtTheLargestText(
    label: String, lines: Double
  ) async throws {
    let app = try AppWithMac()
    app.window.window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    var snapshot = MacSnapshot.studio()
    snapshot.repositories[0].worktrees[0].path = "/app"
    #expect(await app.connects(answering: snapshot))
    let reader = AccessibilityClient(app.window)
    try await app.openPage()
    let shown = try #require(await reader.finds(label), "\(reader.labels)")
    let largest = UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
    let line = UIFont.preferredFont(forTextStyle: .body, compatibleWith: largest).lineHeight
    #expect(
      shown.accessibilityFrame.height < (lines + 0.6) * line, "\(shown.accessibilityFrame), a line is \(line) high")
  }

  @Test(.timeLimit(.minutes(2)), arguments: [CGSize(width: 375, height: 2400), CGSize(width: 744, height: 2400)])
  func aFilesSizeNeverStandsOverItsNameAtAnyTextSize(window: CGSize) async throws {
    let app = try AppWithMac(size: window)
    app.window.window.traitOverrides.horizontalSizeClass = window.width < 600 ? .compact : .regular
    #expect(await app.connects())
    let files = app.mac.files
    app.browseFiles()
    try #require(await app.window.becomes { files.asks.count == 1 })
    let large: Int64 = 999_900_000
    files.answer(
      0,
      .success(
        .entries([
          .file("a long file name that wraps onto two lines.swift", size: large),
          .file("AnotherVeryLongFileNameWithoutAnySpacesAtAllInIt.swift", size: large),
          RemoteFileListResult.Entry(
            name: "a link with a long name that wraps as well.swift", kind: .symlink, size: large, mtime: 0,
            targetKind: .file),
          .file("short.txt"),
        ])))

    let categories: [UIContentSizeCategory] = [
      .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
      .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
      .accessibilityExtraExtraExtraLarge,
    ]
    for category in categories {
      app.window.window.traitOverrides.preferredContentSizeCategory = category
      let rows = try await Self.laidOutRows(of: app, count: 4)
      for texts in rows {
        try #require(texts.count >= 2, "\(category.rawValue): no name and size to compare in \(texts)")
        for (index, text) in texts.enumerated() {
          for other in texts.dropFirst(index + 1) {
            #expect(
              !text.insetBy(dx: 0.5, dy: 0.5).intersects(other),
              "\(category.rawValue): \(text) stands over \(other)")
          }
        }
      }
    }
  }

  /// The frames of the texts in each row of the folder list, once they have stopped moving.
  static func laidOutRows(of app: AppWithMac, count: Int) async throws -> [[CGRect]] {
    var rows: [[CGRect]] = []
    var unchangedFrames = 0
    let isSettled = await app.window.becomes {
      let sheet = app.window.window.rootViewController?.presentedViewController?.view
      let cells = (sheet?.all(UICollectionViewCell.self) ?? []).filter { !$0.isHidden }
      let now = cells.sorted { $0.frameInWindow.minY < $1.frameInWindow.minY }.map { textFrames(in: $0.layer) }
      unchangedFrames = now == rows ? unchangedFrames + 1 : 0
      rows = now
      return rows.count == count && unchangedFrames >= 20
    }
    try #require(isSettled, "the folder list doesn't settle: \(rows)")
    return rows
  }

  static func textFrames(in layer: CALayer) -> [CGRect] {
    let isText = String(describing: type(of: layer)) == "CGDrawingLayer"
    return (isText ? [layer.convert(layer.bounds, to: nil)] : []) + (layer.sublayers ?? []).flatMap(textFrames)
  }

  private static func row(_ name: String, _ reader: AccessibilityClient) async throws -> NSObject {
    let isRow = { (label: String) in label.split(separator: ", ").contains(Substring(name)) }
    let row = await reader.finds(where: isRow)
    return try #require(row, "\(name) isn't shown: \(reader.labels)")
  }

  private static func title(_ app: AppWithMac) throws -> String? {
    let bars = app.window.window.all(UINavigationBar.self)
    return try #require(bars.last, "no navigation bar").topItem?.title
  }
}
