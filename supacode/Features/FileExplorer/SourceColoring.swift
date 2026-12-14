import AppKit
import Highlightr

/// Colors the source in a text storage, again after every edit. Highlighting runs
/// off the main actor and its result arrives as one edit, so a long file holds up
/// neither the editor nor the file opened after it.
@MainActor
final class SourceColoring: NSObject, NSTextStorageDelegate {
  private let storage: NSTextStorage
  private var highlighter: SourceHighlighter
  private var tasks: [UUID: Task<Void, Never>] = [:]

  /// highlight.js language id; nil leaves the text plain.
  var language: String? {
    didSet {
      if language != oldValue { colorEverything() }
    }
  }

  var isDark: Bool {
    didSet {
      guard isDark != oldValue else { return }
      highlighter = SourceHighlighter(isDark: isDark)
      colorEverything()
    }
  }

  nonisolated deinit {}

  init(_ storage: NSTextStorage, language: String?, isDark: Bool) {
    self.storage = storage
    self.language = language
    self.isDark = isDark
    highlighter = SourceHighlighter(isDark: isDark)
    super.init()
    storage.delegate = self
    colorEverything()
  }

  func stop() {
    storage.delegate = nil
    cancelAll()
  }

  func textStorage(
    _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
    range editedRange: NSRange, changeInLength delta: Int
  ) {
    guard editedMask.contains(.editedCharacters) else { return }
    color((textStorage.string as NSString).paragraphRange(for: editedRange))
  }

  private func colorEverything() {
    cancelAll()
    color(NSRange(location: 0, length: storage.length))
  }

  private func cancelAll() {
    for task in tasks.values { task.cancel() }
    tasks.removeAll()
  }

  private func color(_ range: NSRange) {
    guard let language, range.length > 0 else { return }
    let source = (storage.string as NSString).substring(with: range)
    let id = UUID()
    tasks[id] = Task { [weak self, highlighter] in
      let colored = await highlighter.highlight(source, as: language)
      guard let self, !Task.isCancelled else { return }
      tasks[id] = nil
      if let colored { apply(colored.text, to: range) }
    }
  }

  /// Text edited since it was read gets its colors from that edit.
  private func apply(_ colored: NSAttributedString, to range: NSRange) {
    guard NSMaxRange(range) <= storage.length,
      (storage.string as NSString).substring(with: range) == colored.string
    else { return }
    storage.beginEditing()
    colored.enumerateAttributes(in: NSRange(location: 0, length: colored.length)) { attributes, run, _ in
      storage.setAttributes(attributes, range: NSRange(location: range.location + run.location, length: run.length))
    }
    storage.endEditing()
  }
}

/// Highlightr's themes for the two appearances.
enum SourceTheme {
  static let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

  private static let lightBackground = background(of: highlightr(isDark: false))
  private static let darkBackground = background(of: highlightr(isDark: true))

  static func background(isDark: Bool) -> NSColor {
    isDark ? darkBackground : lightBackground
  }

  nonisolated static func highlightr(isDark: Bool) -> Highlightr? {
    let highlightr = Highlightr()
    highlightr?.setTheme(to: isDark ? "xcode-dark" : "xcode")
    return highlightr
  }

  private static func background(of highlightr: Highlightr?) -> NSColor {
    highlightr?.theme.themeBackgroundColor ?? .textBackgroundColor
  }
}

private nonisolated struct ColoredSource: @unchecked Sendable {
  let text: NSAttributedString
}

/// One editor's Highlightr, which isn't thread safe and is slow to create.
private actor SourceHighlighter {
  private let isDark: Bool
  private lazy var highlightr = makeHighlightr()

  init(isDark: Bool) {
    self.isDark = isDark
  }

  func highlight(_ source: String, as language: String) -> ColoredSource? {
    guard !Task.isCancelled else { return nil }
    return highlightr?.highlight(source, as: language).map(ColoredSource.init)
  }

  private func makeHighlightr() -> Highlightr? {
    let highlightr = SourceTheme.highlightr(isDark: isDark)
    highlightr?.theme.setCodeFont(.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular))
    return highlightr
  }
}
