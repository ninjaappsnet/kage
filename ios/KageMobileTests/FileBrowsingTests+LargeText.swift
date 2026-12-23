import SwiftUI
import Testing
import UIKit

@testable import KageMobileKit

extension FileBrowsingTests {
  private static let longNames = [
    "1 a folder of quarterly reports about the new build and cost",
    "2 the meeting notes about the release plan for next year.txt",
    "3AVeryLongFileNameWithoutAnySpacesThatKeepsGoingOnAndOnX.txt",
    "4 a link to the settings the build server reads at start now",
  ]

  private nonisolated static let windows = [CGSize(width: 375, height: 2400), CGSize(width: 744, height: 2400)]

  @Test(.timeLimit(.minutes(3)), arguments: windows)
  func atAccessibilitySizesANameIsWholeAndEveryLineOfItsRowStartsAtOneEdge(window: CGSize) async throws {
    let app = try await Self.folderOfLongNames(window: window)
    for category: UIContentSizeCategory in [
      .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge,
      .accessibilityExtraExtraExtraLarge,
    ] {
      app.window.window.traitOverrides.preferredContentSizeCategory = category
      let rows = try await Self.laidOutRows(of: app, count: Self.longNames.count)
      let font = Self.body(at: category)
      let leading = try #require(Self.cells(of: app).first).frameInWindow.minX
      let edges = rows.compactMap { row in row.map(\.minX).min() }
      #expect((edges.max() ?? 0) - (edges.min() ?? 0) < 1, "\(category.rawValue): the rows start apart: \(edges)")
      for (row, name) in zip(rows, Self.longNames) {
        let texts = row.sorted { $0.minY < $1.minY }
        let shown = try #require(texts.first, "\(category.rawValue): \(name) has no text")
        let lines = (shown.height / font.lineHeight).rounded()
        let oneLine = (name as NSString).size(withAttributes: [.font: font]).width
        #expect(lines * shown.width >= oneLine * 0.98, "\(category.rawValue): \(name) is cut at \(shown)")
        #expect(
          shown.minX - leading > font.lineHeight * 0.8, "\(category.rawValue): \(name) runs under its icon: \(shown)")
        for (index, text) in texts.enumerated() {
          #expect(abs(text.minX - shown.minX) < 1, "\(category.rawValue): \(text) starts apart from \(shown)")
          for other in texts.dropFirst(index + 1) {
            #expect(
              !text.insetBy(dx: 0.5, dy: 0.5).intersects(other), "\(category.rawValue): \(text) stands over \(other)")
          }
        }
      }
    }
  }

  @Test(.timeLimit(.minutes(3)), arguments: windows)
  func atOtherSizesANameKeepsTwoLinesAndItsSizeTrails(window: CGSize) async throws {
    let app = try await Self.folderOfLongNames(window: window)
    for category: UIContentSizeCategory in [
      .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
    ] {
      app.window.window.traitOverrides.preferredContentSizeCategory = category
      let rows = try await Self.laidOutRows(of: app, count: Self.longNames.count)
      let font = Self.body(at: category)
      var trailingEdges: [CGFloat] = []
      for (row, name) in zip(rows, Self.longNames).dropFirst() {
        let texts = row.sorted { $0.width > $1.width }
        let shown = try #require(texts.first)
        let size = try #require(
          texts.dropFirst().max { $0.maxX < $1.maxX }, "\(category.rawValue): \(name) has no size in \(row)")
        #expect((shown.height / font.lineHeight).rounded() <= 2, "\(category.rawValue): \(name) takes \(shown)")
        #expect(size.minX >= shown.maxX - 0.5, "\(category.rawValue): the size \(size) doesn't trail \(shown)")
        #expect(size.minY < shown.minY + font.lineHeight, "\(category.rawValue): the size \(size) is below \(shown)")
        trailingEdges.append(size.maxX)
      }
      #expect(
        (trailingEdges.max() ?? 0) - (trailingEdges.min() ?? 0) < 1,
        "\(category.rawValue): the sizes don't end at one edge: \(trailingEdges)")
    }
  }

  @Test(.timeLimit(.minutes(2)), arguments: [UIContentSizeCategory.large, .extraExtraExtraLarge])
  func atOtherSizesACutNameIsCutInTheMiddle(category: UIContentSizeCategory) async throws {
    let app = try await Self.folderOfLongNames(window: Self.windows[0])
    app.window.window.traitOverrides.preferredContentSizeCategory = category
    _ = try await Self.laidOutRows(of: app, count: Self.longNames.count)
    let name = Self.longNames[2]
    let row = try #require(Self.cells(of: app).dropFirst(2).first)
    let drawn = try #require(Self.textLayers(in: row.layer).max { $0.bounds.width < $1.bounds.width })
    let font = Self.body(at: category)
    try #require(
      (name as NSString).size(withAttributes: [.font: font]).width > 2 * drawn.bounds.width,
      "\(name) isn't cut at \(drawn.bounds)")

    var differences: [Text.TruncationMode: Double] = [:]
    for mode in [Text.TruncationMode.head, .middle, .tail] {
      for extra in [0.5, 2, 4, 8, 12, 16, 24] {
        let reference = try ShownWindow(
          Text(name)
            .lineLimit(2)
            .truncationMode(mode)
            .frame(width: drawn.bounds.width + extra, alignment: .leading)
            .dynamicTypeSize(try #require(DynamicTypeSize(category))))
        var text: CALayer?
        try #require(
          await reference.becomes {
            text = Self.textLayers(in: reference.window.layer).first
            return text != nil
          })
        let difference = try Self.difference(drawn, try #require(text))
        differences[mode] = min(difference, differences[mode] ?? 1)
      }
    }
    let middle = try #require(differences[.middle])
    #expect(middle < 0.001, "not cut in the middle: \(differences)")
    #expect(
      (differences[.tail] ?? 0) > 0.001 && (differences[.head] ?? 0) > 0.001, "no cut to tell apart: \(differences)")
  }

  private static func folderOfLongNames(window: CGSize) async throws -> AppWithMac {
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
          .folder(longNames[0]),
          .file(longNames[1], size: large),
          .file(longNames[2], size: large),
          RemoteFileListResult.Entry(
            name: longNames[3], kind: .symlink, size: large, mtime: 0, targetKind: .file),
        ])))
    return app
  }

  private static func body(at category: UIContentSizeCategory) -> UIFont {
    .preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
  }

  private static func cells(of app: AppWithMac) -> [UICollectionViewCell] {
    let sheet = app.window.window.rootViewController?.presentedViewController?.view
    let cells = (sheet?.all(UICollectionViewCell.self) ?? []).filter { !$0.isHidden }
    return cells.sorted { $0.frameInWindow.minY < $1.frameInWindow.minY }
  }

  private static func textLayers(in layer: CALayer) -> [CALayer] {
    let isText = String(describing: type(of: layer)) == "CGDrawingLayer"
    return (isText ? [layer] : []) + (layer.sublayers ?? []).flatMap(textLayers)
  }

  /// The share of bytes in which two layers' drawings differ, over the larger of their sizes.
  private static func difference(_ first: CALayer, _ second: CALayer) throws -> Double {
    let size = CGSize(
      width: max(first.bounds.width, second.bounds.width).rounded(.up),
      height: max(first.bounds.height, second.bounds.height).rounded(.up))
    let drawings = try [first, second].map { layer in
      let format = UIGraphicsImageRendererFormat()
      format.scale = 2
      let image = UIGraphicsImageRenderer(size: size, format: format).image { layer.render(in: $0.cgContext) }
      return try #require(image.cgImage?.dataProvider?.data as Data?)
    }
    try #require(drawings[0].contains { $0 != 0 }, "nothing is drawn")
    let differing = zip(drawings[0], drawings[1]).count { $0 != $1 }
    return Double(differing) / Double(drawings[0].count)
  }
}
