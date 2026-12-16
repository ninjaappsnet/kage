import UIKit

private final class ComposedPosition: UITextPosition {
  let offset: Int

  init(_ offset: Int) { self.offset = offset }
}

private final class ComposedRange: UITextRange {
  let range: NSRange

  init(_ range: NSRange) { self.range = range }

  override var start: UITextPosition { ComposedPosition(range.lowerBound) }
  override var end: UITextPosition { ComposedPosition(range.upperBound) }
  override var isEmpty: Bool { range.length == 0 }
}

/// To the text system the terminal is one line break and what an input method is still composing. The line break is
/// there to be deleted: iOS stops repeating a held delete key at the start of a text.
extension TerminalTypingView: UITextInput {
  var hasText: Bool { true }

  func insertText(_ text: String) {
    guard !text.isEmpty else { return compose("") }
    guard !isLateRepeat(text) else { return }
    guard composed.isEmpty || text != composed + "\r" else {
      writeComposed()
      return write("\n")
    }
    write(text)
  }

  func deleteBackward() {
    guard composed.isEmpty else {
      composed.removeLast()
      return
    }
    if !isLateRepeat(KeyPressWatch.delete) { writeDelete() }
  }

  func setMarkedText(_ text: String?, selectedRange: NSRange) {
    compose(text ?? "")
    selection = selectedRange
  }

  func unmarkText() { writeComposed() }

  var markedTextRange: UITextRange? {
    composed.isEmpty ? nil : ComposedRange(NSRange(location: 1, length: composed.utf16.count))
  }

  var selectedTextRange: UITextRange? {
    get {
      let selected = composed.isEmpty ? NSRange(location: 0, length: 0) : selection
      return ComposedRange(NSRange(location: 1 + selected.location, length: selected.length))
    }
    set {
      guard let range = (newValue as? ComposedRange)?.range else { return }
      let start = max(1, range.lowerBound)
      selection = NSRange(location: start - 1, length: max(start, range.upperBound) - start)
    }
  }

  func text(in range: UITextRange) -> String? {
    guard let range = range as? ComposedRange, range.range.upperBound <= length else { return nil }
    return (text as NSString).substring(with: range.range)
  }

  func replace(_ range: UITextRange, withText text: String) { insertText(text) }

  var beginningOfDocument: UITextPosition { ComposedPosition(0) }
  var endOfDocument: UITextPosition { ComposedPosition(length) }

  func textRange(from start: UITextPosition, to end: UITextPosition) -> UITextRange? {
    let (start, end) = (offset(of: start), offset(of: end))
    return ComposedRange(NSRange(location: min(start, end), length: abs(end - start)))
  }

  func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
    let place = self.offset(of: position) + offset
    return (0...length).contains(place) ? ComposedPosition(place) : nil
  }

  func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
    switch direction {
    case .left: self.position(from: position, offset: -offset)
    case .right: self.position(from: position, offset: offset)
    default: nil
    }
  }

  func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
    let (first, second) = (offset(of: position), offset(of: other))
    return first == second ? .orderedSame : first < second ? .orderedAscending : .orderedDescending
  }

  func offset(from: UITextPosition, to position: UITextPosition) -> Int { offset(of: position) - offset(of: from) }

  func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
    direction == .left || direction == .up ? range.start : range.end
  }

  func characterRange(
    byExtending position: UITextPosition, in direction: UITextLayoutDirection
  ) -> UITextRange? {
    let isBackwards = direction == .left || direction == .up
    return textRange(from: position, to: isBackwards ? beginningOfDocument : endOfDocument)
  }

  func baseWritingDirection(
    for position: UITextPosition, in direction: UITextStorageDirection
  ) -> NSWritingDirection { .natural }

  func setBaseWritingDirection(_ direction: NSWritingDirection, for range: UITextRange) {}

  func firstRect(for range: UITextRange) -> CGRect { composing.frame }

  func caretRect(for position: UITextPosition) -> CGRect {
    CGRect(x: composing.frame.maxX, y: composing.frame.minY, width: 0, height: composing.frame.height)
  }

  func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }
  func closestPosition(to point: CGPoint) -> UITextPosition? { endOfDocument }
  func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.end }
  func characterRange(at point: CGPoint) -> UITextRange? { nil }

  private var text: String { "\n" + composed }
  private var length: Int { text.utf16.count }

  private func offset(of position: UITextPosition) -> Int { (position as? ComposedPosition)?.offset ?? 0 }
}
