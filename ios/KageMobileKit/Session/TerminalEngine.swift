import Foundation
import GhosttyVt

final class TerminalEngine {
  static let historyLines = 10_000

  private let terminal: GhosttyTerminal
  private let state: GhosttyRenderState
  private var rowIterator: GhosttyRenderStateRowIterator?
  private var cellIterator: GhosttyRenderStateRowCells?
  private var window = TerminalWindow.sessionRows
  private var captured: Captured?
  private var shown: TerminalPicture
  private var version = 0
  private(set) var isHeld = false
  private(set) var holdsBegun = 0

  private struct Captured {
    var totalRows: Int
    var firstRow: Int
    var cursor: TerminalCursor?
  }

  init?(number: Int, columns: Int, rows: Int) {
    var terminal: GhosttyTerminal?
    var state: GhosttyRenderState?
    ghostty_terminal_new(nil, &terminal, UInt16(clamping: columns), UInt16(clamping: rows))
    ghostty_render_state_new(nil, &state)
    ghostty_render_state_row_iterator_new(nil, &rowIterator)
    ghostty_render_state_row_cells_new(nil, &cellIterator)
    guard let terminal, let state, rowIterator != nil, cellIterator != nil else {
      ghostty_render_state_row_cells_free(cellIterator)
      ghostty_render_state_row_iterator_free(rowIterator)
      ghostty_render_state_free(state)
      ghostty_terminal_free(terminal)
      return nil
    }
    self.terminal = terminal
    self.state = state
    shown = TerminalPicture(terminal: number, columns: columns, sessionRows: rows)
    var historyLines = Self.historyLines
    ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, &historyLines)
    ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_USERDATA, Unmanaged.passUnretained(self).toOpaque())
    let hold: GhosttyTerminalRenderHoldFn = { _, engine, isHeld in
      guard let engine else { return }
      Unmanaged<TerminalEngine>.fromOpaque(engine).takeUnretainedValue().holdChanged(isHeld)
    }
    ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_RENDER_HOLD, unsafeBitCast(hold, to: UnsafeRawPointer.self))
  }

  deinit {
    ghostty_render_state_row_cells_free(cellIterator)
    ghostty_render_state_row_iterator_free(rowIterator)
    ghostty_render_state_free(state)
    ghostty_terminal_free(terminal)
  }

  func feed(_ output: Data) {
    output.withUnsafeBytes { bytes in
      ghostty_terminal_vt_write(terminal, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
    }
  }

  func endHold() {
    var synchronizedOutput = GhosttyTerminalModeConfig(mode: ghostty_mode_new(2026, false), value: false)
    ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_MODE, &synchronizedOutput)
    isHeld = false
  }

  func capture() {
    ghostty_render_state_update(state, terminal)
    let cursorRow = Int(value(GHOSTTY_TERMINAL_DATA_CURSOR_Y, UInt16(0)))
    let scrollbar = value(GHOSTTY_TERMINAL_DATA_SCROLLBAR, GhosttyTerminalScrollbar())
    var overscan = GhosttyRenderStateOverscan()
    ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_OVERSCAN, &overscan)
    let totalRows = Int(scrollbar.total)
    var cursor: TerminalCursor?
    if value(GHOSTTY_TERMINAL_DATA_CURSOR_VISIBLE, false) {
      cursor = TerminalCursor(
        row: totalRows - shown.sessionRows + cursorRow, column: Int(value(GHOSTTY_TERMINAL_DATA_CURSOR_X, UInt16(0))),
        shape: cursorShape())
    }
    captured = Captured(
      totalRows: totalRows, firstRow: Int(scrollbar.offset) - Int(overscan.above), cursor: cursor)
  }

  func picture(_ window: TerminalWindow) -> TerminalPicture {
    if !isHeld || captured == nil {
      move(to: window)
      capture()
    }
    read()
    return shown
  }

  private func holdChanged(_ isHeld: Bool) {
    if isHeld {
      capture()
      holdsBegun += 1
    }
    self.isHeld = isHeld
  }

  private func move(to window: TerminalWindow) {
    guard window != self.window else { return }
    self.window = window
    let extra = UInt16(clamping: max(0, window.height - shown.sessionRows))
    var overscan = GhosttyRenderStateOverscan(above: extra, below: extra)
    ghostty_render_state_set(state, GHOSTTY_RENDER_STATE_OPTION_OVERSCAN, &overscan)
    var place = GhosttyTerminalScrollViewport()
    place.tag = GHOSTTY_SCROLL_VIEWPORT_BOTTOM
    if let top = window.top {
      place.tag = GHOSTTY_SCROLL_VIEWPORT_ROW
      place.value.row = max(0, top)
    }
    ghostty_terminal_scroll_viewport(terminal, place)
  }

  private func read() {
    guard let captured else { return }
    var change = GHOSTTY_RENDER_STATE_DIRTY_FALSE
    ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_DIRTY, &change)
    if change != GHOSTTY_RENDER_STATE_DIRTY_FALSE || captured.firstRow != shown.firstRow || shown.lines.isEmpty {
      readPalette()
      readLines(all: change == GHOSTTY_RENDER_STATE_DIRTY_FULL || captured.firstRow != shown.firstRow)
      ghostty_render_state_clean(state)
    }
    shown.totalRows = captured.totalRows
    shown.firstRow = captured.firstRow
    shown.cursor = captured.cursor.map(onWideCharacter)
  }

  private func readLines(all: Bool) {
    var overscan = GhosttyRenderStateOverscan()
    ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_OVERSCAN, &overscan)
    let count = Int(overscan.above) + shown.sessionRows + Int(overscan.below)
    let readsAll = all || count != shown.lines.count
    if count != shown.lines.count {
      shown.lines = Array(repeating: TerminalLine(cells: []), count: count)
      shown.versions = Array(repeating: 0, count: count)
    }
    ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &rowIterator)
    version += 1
    for index in 0..<count where ghostty_render_state_row_iterator_next(rowIterator) {
      var isDirty = readsAll
      if !readsAll { ghostty_render_state_row_get(rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_DIRTY, &isDirty) }
      guard isDirty else { continue }
      shown.lines[index] = readLine()
      shown.versions[index] = version
    }
  }

  private func readLine() -> TerminalLine {
    ghostty_render_state_row_get(rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cellIterator)
    var cells: [TerminalCell] = []
    cells.reserveCapacity(shown.columns)
    var lastStyle: (id: UInt16, style: TerminalStyle) = (0, TerminalStyle())
    while ghostty_render_state_row_cells_next(cellIterator) {
      var raw: GhosttyCell = 0
      ghostty_render_state_row_cells_get(cellIterator, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &raw)
      cells.append(raw == 0 ? .blank : readCell(raw, &lastStyle))
    }
    return TerminalLine(cells: cells)
  }

  private func readCell(_ raw: GhosttyCell, _ lastStyle: inout (id: UInt16, style: TerminalStyle)) -> TerminalCell {
    var cell = TerminalCell()
    var width = GHOSTTY_CELL_WIDE_NARROW
    ghostty_cell_get(raw, GHOSTTY_CELL_DATA_WIDE, &width)
    if width == GHOSTTY_CELL_WIDE_WIDE { cell.width = .wide }
    if width == GHOSTTY_CELL_WIDE_SPACER_TAIL { cell.width = .coveredByWide }
    var styleID: UInt16 = 0
    ghostty_cell_get(raw, GHOSTTY_CELL_DATA_STYLE_ID, &styleID)
    if styleID != lastStyle.id { lastStyle = (styleID, readStyle()) }
    cell.style = lastStyle.style
    var content = GHOSTTY_CELL_CONTENT_CODEPOINT
    ghostty_cell_get(raw, GHOSTTY_CELL_DATA_CONTENT_TAG, &content)
    switch content {
    case GHOSTTY_CELL_CONTENT_CODEPOINT:
      var codepoint: UInt32 = 0
      ghostty_cell_get(raw, GHOSTTY_CELL_DATA_CODEPOINT, &codepoint)
      if codepoint != 0, let scalar = Unicode.Scalar(codepoint) { cell.text = String(Character(scalar)) }
    case GHOSTTY_CELL_CONTENT_CODEPOINT_GRAPHEME:
      cell.text = readCluster()
    case GHOSTTY_CELL_CONTENT_BG_COLOR_PALETTE:
      var index: GhosttyColorPaletteIndex = 0
      ghostty_cell_get(raw, GHOSTTY_CELL_DATA_COLOR_PALETTE, &index)
      cell.style.background = .palette(index)
    case GHOSTTY_CELL_CONTENT_BG_COLOR_RGB:
      var color = GhosttyColorRgb()
      ghostty_cell_get(raw, GHOSTTY_CELL_DATA_COLOR_RGB, &color)
      cell.style.background = .rgb(TerminalRGB(color))
    default:
      break
    }
    return cell
  }

  private func readCluster() -> String {
    var length: UInt32 = 0
    ghostty_render_state_row_cells_get(cellIterator, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_LEN, &length)
    var codepoints = [UInt32](repeating: 0, count: Int(length))
    ghostty_render_state_row_cells_get(cellIterator, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_BUF, &codepoints)
    return codepoints.compactMap(Unicode.Scalar.init).reduce(into: "") { $0.unicodeScalars.append($1) }
  }

  private func readStyle() -> TerminalStyle {
    var style = GhosttyStyle()
    style.size = MemoryLayout<GhosttyStyle>.size
    ghostty_render_state_row_cells_get(cellIterator, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style)
    return TerminalStyle(style)
  }

  private func readPalette() {
    var colors = GhosttyRenderStateColors()
    colors.size = MemoryLayout<GhosttyRenderStateColors>.size
    ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors)
    let palette = withUnsafeBytes(of: &colors.palette) { $0.bindMemory(to: GhosttyColorRgb.self).map(TerminalRGB.init) }
    if palette != shown.palette { shown.palette = palette }
  }

  private func cursorShape() -> TerminalCursor.Shape {
    var style = GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_BLOCK
    ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_CURSOR_VISUAL_STYLE, &style)
    switch style {
    case GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_BAR: return .bar
    case GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_UNDERLINE: return .underline
    case GHOSTTY_RENDER_STATE_CURSOR_VISUAL_STYLE_BLOCK_HOLLOW: return .hollowBlock
    default: return .block
    }
  }

  private func onWideCharacter(_ cursor: TerminalCursor) -> TerminalCursor {
    let index = cursor.row - shown.firstRow
    guard shown.lines.indices.contains(index), cursor.column > 0,
      shown.lines[index].cells[cursor.column].width == .coveredByWide
    else { return cursor }
    return TerminalCursor(row: cursor.row, column: cursor.column - 1, shape: cursor.shape)
  }

  private func value<Value>(_ kind: GhosttyTerminalData, _ initial: Value) -> Value {
    var value = initial
    ghostty_terminal_get(terminal, kind, &value)
    return value
  }
}

extension TerminalRGB {
  init(_ color: GhosttyColorRgb) { self.init(red: color.r, green: color.g, blue: color.b) }
}

extension TerminalColor {
  init(_ color: GhosttyStyleColor) {
    switch color.tag {
    case GHOSTTY_STYLE_COLOR_PALETTE: self = .palette(color.value.palette)
    case GHOSTTY_STYLE_COLOR_RGB: self = .rgb(TerminalRGB(color.value.rgb))
    default: self = .standard
    }
  }
}

extension TerminalStyle {
  init(_ style: GhosttyStyle) {
    let traits: [(Bool, Traits)] = [
      (style.bold, .bold), (style.faint, .dim), (style.italic, .italic), (style.inverse, .inverse),
      (style.invisible, .invisible), (style.strikethrough, .strikethrough),
    ]
    self.init(
      foreground: TerminalColor(style.fg_color), background: TerminalColor(style.bg_color),
      underlineColor: TerminalColor(style.underline_color), traits: Traits(traits.filter(\.0).map(\.1)),
      underline: Underline(rawValue: style.underline) ?? .single)
  }
}
