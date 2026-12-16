import CoreText
import UIKit

@MainActor
final class TerminalPainter {
  private struct Look {
    var ink: CGColor
    var font: Int
    var paper: CGColor?
    var style: TerminalStyle
  }

  private struct Batch: Hashable {
    var ink: CGColor
    var font: Int
  }

  private struct Glyphs {
    var glyphs: [CGGlyph] = []
    var positions: [CGPoint] = []
  }

  private struct Run {
    var look: Look
    var columns: Range<Int>
    var top: CGFloat
  }

  private struct OtherText {
    var cell: TerminalCell
    var look: Look
    var origin: CGPoint
  }

  private struct Pen {
    var thickness: CGFloat
    var ink: CGColor
    var dashes: [CGFloat] = []
  }

  private struct Drawing {
    var columns: Range<Int>
    var glyphs: [Batch: Glyphs] = [:]
    var otherText: [OtherText] = []
    var lined: [Run] = []
  }

  let layout: TerminalLayout
  let traits: UITraitCollection

  private let pixel: CGFloat
  private let text: CGColor
  private let dimText: CGColor
  private let paper: CGColor
  private let fonts: [CTFont]
  private let baseline: CGFloat
  private var palette: [TerminalRGB] = []
  private var looks: [TerminalStyle: Look] = [:]
  private var glyphs: [[UInt16: CGGlyph]]

  init(layout: TerminalLayout, traits: UITraitCollection) {
    self.layout = layout
    self.traits = traits
    pixel = 1 / max(1, traits.displayScale)
    let label = UIColor.label.resolvedColor(with: traits)
    text = label.cgColor
    dimText = label.withAlphaComponent(Self.dimming).cgColor
    paper = UIColor.systemBackground.resolvedColor(with: traits).cgColor
    let regular = UIFont.monospacedSystemFont(ofSize: layout.fontSize, weight: .regular)
    let bold = UIFont.monospacedSystemFont(ofSize: layout.fontSize, weight: .bold)
    fonts = [regular, bold, Self.italic(regular), Self.italic(bold)]
    glyphs = Array(repeating: [:], count: fonts.count)
    let slack = layout.cell.height - regular.lineHeight
    baseline = ((regular.ascender + slack / 2) / pixel).rounded() * pixel
  }

  nonisolated deinit {}

  private static let dimming: CGFloat = 0.5

  func draw(_ picture: TerminalPicture, offset: CGPoint, area: CGRect, in context: CGContext) {
    if palette != picture.palette {
      palette = picture.palette
      looks = [:]
    }
    context.setFillColor(paper)
    context.fill(area)
    context.translateBy(x: -offset.x, y: 0)
    var drawing = Drawing(columns: columns(from: offset.x + area.minX, to: offset.x + area.maxX))
    for index in picture.lines.indices {
      let top = CGFloat(picture.firstRow + index) * layout.cell.height - offset.y
      guard top < area.maxY, top + layout.cell.height > area.minY else { continue }
      let cursor = picture.cursor.flatMap { $0.row == picture.firstRow + index ? $0 : nil }
      add(picture.lines[index], cursor: cursor, top: top, to: &drawing, in: context)
    }
    context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    for (batch, text) in drawing.glyphs {
      context.setFillColor(batch.ink)
      CTFontDrawGlyphs(fonts[batch.font], text.glyphs, text.positions, text.glyphs.count, context)
    }
    for other in drawing.otherText { drawWithAnyFont(other, in: context) }
    for run in drawing.lined { drawLines(run, in: context) }
    drawCursor(picture, offset: offset.y, in: context)
  }

  private func columns(from left: CGFloat, to right: CGFloat) -> Range<Int> {
    let first = max(0, Int(left / layout.cell.width) - 1)
    return first..<max(first, Int((right / layout.cell.width).rounded(.up)) + 1)
  }

  private static func italic(_ font: UIFont) -> UIFont {
    font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(.traitItalic))
      .map { UIFont(descriptor: $0, size: font.pointSize) } ?? font
  }

  private func rect(_ columns: Range<Int>, top: CGFloat) -> CGRect {
    let left = (CGFloat(columns.lowerBound) * layout.cell.width / pixel).rounded() * pixel
    let right = (CGFloat(columns.upperBound) * layout.cell.width / pixel).rounded() * pixel
    return CGRect(x: left, y: top, width: right - left, height: layout.cell.height)
  }

  private func add(
    _ line: TerminalLine, cursor: TerminalCursor?, top: CGFloat, to drawing: inout Drawing, in context: CGContext
  ) {
    var block = 0..<0
    if let cursor, cursor.shape == .block { block = columns(of: cursor, in: line) }
    let last = min(drawing.columns.upperBound, line.cells.count)
    var start = drawing.columns.lowerBound
    while start < last {
      let style = line.cells[start].style
      let isCursor = block.contains(start)
      var end = start + 1
      while end < last, block.contains(end) == isCursor, line.cells[end].style == style { end += 1 }
      add(Run(look: look(style, isCursor: isCursor), columns: start..<end, top: top), line, to: &drawing, in: context)
      start = end
    }
  }

  private func add(_ run: Run, _ line: TerminalLine, to drawing: inout Drawing, in context: CGContext) {
    if let paper = run.look.paper {
      context.setFillColor(paper)
      context.fill(rect(run.columns, top: run.top))
    }
    guard !run.look.style.traits.contains(.invisible) else { return }
    if run.look.style.underline != .none || run.look.style.traits.contains(.strikethrough) { drawing.lined.append(run) }
    var known = Glyphs()
    for column in run.columns {
      let cell = line.cells[column]
      if cell.text.isEmpty || cell.text == " " { continue }
      let left = CGFloat(column) * layout.cell.width
      if cell.width == .narrow, let glyph = glyph(cell.text, font: run.look.font) {
        known.glyphs.append(glyph)
        known.positions.append(CGPoint(x: left, y: -(run.top + baseline)))
      } else {
        drawing.otherText.append(
          OtherText(cell: cell, look: run.look, origin: CGPoint(x: left, y: run.top + baseline)))
      }
    }
    guard !known.glyphs.isEmpty else { return }
    let batch = Batch(ink: run.look.ink, font: run.look.font)
    drawing.glyphs[batch, default: Glyphs()].glyphs += known.glyphs
    drawing.glyphs[batch, default: Glyphs()].positions += known.positions
  }

  private func glyph(_ text: String, font: Int) -> CGGlyph? {
    var units = text.utf16.makeIterator()
    guard let unit = units.next(), units.next() == nil else { return nil }
    if let glyph = glyphs[font][unit] { return glyph == 0 ? nil : glyph }
    var glyph: CGGlyph = 0
    CTFontGetGlyphsForCharacters(fonts[font], [unit], &glyph, 1)
    glyphs[font][unit] = glyph
    return glyph == 0 ? nil : glyph
  }

  private func columns(of cursor: TerminalCursor, in line: TerminalLine) -> Range<Int> {
    let isWide = line.cells.indices.contains(cursor.column) && line.cells[cursor.column].width == .wide
    return cursor.column..<cursor.column + (isWide ? 2 : 1)
  }

  private func look(_ style: TerminalStyle, isCursor: Bool) -> Look {
    var style = style
    if isCursor { style.traits.formSymmetricDifference(.inverse) }
    if let look = looks[style] { return look }
    let isInverse = style.traits.contains(.inverse)
    let isDim = style.traits.contains(.dim)
    let front = color(style.foreground)
    let back = color(style.background)
    let ink = isInverse ? back ?? paper : front ?? (isDim ? dimText : text)
    let needsDimming = isDim && (isInverse || front != nil)
    let look = Look(
      ink: needsDimming ? ink.copy(alpha: Self.dimming) ?? ink : ink,
      font: (style.traits.contains(.bold) ? 1 : 0) + (style.traits.contains(.italic) ? 2 : 0),
      paper: isInverse ? front ?? text : back, style: style)
    looks[style] = look
    return look
  }

  private func color(_ color: TerminalColor) -> CGColor? {
    switch color {
    case .standard: nil
    case .palette(let index): palette.indices.contains(Int(index)) ? palette[Int(index)].color : nil
    case .rgb(let rgb): rgb.color
    }
  }

  private func drawWithAnyFont(_ other: OtherText, in context: CGContext) {
    let cell = other.cell
    let string = NSAttributedString(
      string: Self.asText(cell),
      attributes: [.font: fonts[other.look.font], .foregroundColor: UIColor(cgColor: other.look.ink)])
    let line = CTLineCreateWithAttributedString(string)
    let room = layout.cell.width * (cell.width == .wide ? 2 : 1)
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    let squeeze = width > room ? room / width : 1
    context.saveGState()
    context.translateBy(x: other.origin.x, y: other.origin.y)
    context.scaleBy(x: squeeze, y: cell.width == .wide ? squeeze : 1)
    context.textPosition = .zero
    CTLineDraw(line, context)
    context.restoreGState()
  }

  private static func asText(_ cell: TerminalCell) -> String {
    let scalars = cell.text.unicodeScalars
    guard cell.width == .narrow, scalars.count == 1, scalars.first?.properties.isEmoji == true else { return cell.text }
    return cell.text + "\u{FE0E}"
  }

  private func drawLines(_ run: Run, in context: CGContext) {
    let area = rect(run.columns, top: run.top)
    let thickness = max(pixel, (layout.fontSize / 14 / pixel).rounded() * pixel)
    if run.look.style.traits.contains(.strikethrough) {
      let middle = area.minY + baseline - layout.fontSize * 0.3
      stroke(area, at: middle, with: Pen(thickness: thickness, ink: run.look.ink), in: context)
    }
    var pen = Pen(thickness: thickness, ink: color(run.look.style.underlineColor) ?? run.look.ink)
    let low = min(area.minY + baseline + thickness * 2, area.maxY - thickness / 2)
    switch run.look.style.underline {
    case .none: return
    case .single: break
    case .double: stroke(area, at: low - thickness * 2, with: pen, in: context)
    case .dotted: pen.dashes = [thickness, thickness]
    case .dashed: pen.dashes = [thickness * 3, thickness * 2]
    case .curly: return strokeWave(area, at: low - thickness, with: pen, in: context)
    }
    stroke(area, at: low, with: pen, in: context)
  }

  private func stroke(_ area: CGRect, at height: CGFloat, with pen: Pen, in context: CGContext) {
    context.saveGState()
    context.setStrokeColor(pen.ink)
    context.setLineWidth(pen.thickness)
    context.setLineDash(phase: 0, lengths: pen.dashes)
    context.strokeLineSegments(between: [CGPoint(x: area.minX, y: height), CGPoint(x: area.maxX, y: height)])
    context.restoreGState()
  }

  private func strokeWave(_ area: CGRect, at height: CGFloat, with pen: Pen, in context: CGContext) {
    let half = layout.cell.width / 2
    context.setStrokeColor(pen.ink)
    context.setLineWidth(pen.thickness)
    context.move(to: CGPoint(x: area.minX, y: height))
    for step in 0..<Int((area.width / half).rounded()) {
      let start = area.minX + CGFloat(step) * half
      context.addQuadCurve(
        to: CGPoint(x: start + half, y: height),
        control: CGPoint(x: start + half / 2, y: height + (step.isMultiple(of: 2) ? 2 : -2) * pen.thickness))
    }
    context.strokePath()
  }

  private func drawCursor(_ picture: TerminalPicture, offset: CGFloat, in context: CGContext) {
    guard let cursor = picture.cursor, picture.lines.indices.contains(cursor.row - picture.firstRow) else { return }
    let columns = columns(of: cursor, in: picture.lines[cursor.row - picture.firstRow])
    let area = rect(columns, top: CGFloat(cursor.row) * layout.cell.height - offset)
    let thickness = max(pixel, (layout.fontSize / 8 / pixel).rounded() * pixel)
    context.setFillColor(text)
    context.setStrokeColor(text)
    switch cursor.shape {
    case .bar: context.fill(CGRect(x: area.minX, y: area.minY, width: thickness, height: area.height))
    case .underline: context.fill(CGRect(x: area.minX, y: area.maxY - thickness, width: area.width, height: thickness))
    case .hollowBlock: context.stroke(area.insetBy(dx: pixel / 2, dy: pixel / 2), width: pixel)
    case .block: break
    }
  }
}

extension TerminalRGB {
  fileprivate var color: CGColor {
    CGColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
  }
}
