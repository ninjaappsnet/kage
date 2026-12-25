import SwiftUI
import UIKit

/// The one search field of the first screen. It stands in the list's first row, and under the bar for as long as
/// somebody searches. It is the same field in both places, so a search never hands the keyboard from one to another.
@MainActor
final class ListSearch {
  enum Place {
    case row
    case bar
  }

  let field = ListSearchField()
  var changed: (String?) -> Void = { _ in }
  private(set) var isOn = false
  private weak var row: ListSearchSlot.Slot?
  private weak var bar: ListSearchSlot.Slot?
  /// The terminal that had the keyboard before the search.
  private weak var terminal: TerminalTypingView?

  init() {
    field.addAction(UIAction { [weak self] _ in self?.began() }, for: .editingDidBegin)
    field.addAction(UIAction { [weak self] _ in self?.typed() }, for: .editingChanged)
    field.addAction(UIAction { _ in }, for: .editingDidEndOnExit)
    field.onKeyboardTaken = { [weak self] in self?.terminal = $0 ?? self?.terminal }
    field.onEscape = { [weak self] in self?.end() }
  }

  nonisolated deinit {}

  func end() {
    putAway()
    changed(nil)
  }

  /// Before a session opens: what is held then must find no field. The terminal of the session already shown gets the
  /// keyboard back when it had it.
  func putAway(forShownSession isShown: Bool = false) {
    guard isOn else { return }
    let terminal = terminal
    isOn = false
    self.terminal = nil
    field.resignFirstResponder()
    field.text = nil
    settle()
    showTop()
    if isShown, let terminal, terminal.window != nil, !Presentations.cover(terminal) { terminal.becomeFirstResponder() }
  }

  /// The search began or ended elsewhere, as when the app locks.
  func follow(_ words: String?) {
    guard let words else { return putAway() }
    guard !isOn else { return }
    isOn = true
    field.text = words
    settle()
  }

  func arrived(_ slot: ListSearchSlot.Slot, at place: Place) {
    switch place {
    case .row: row = slot
    case .bar: bar = slot
    }
    settle()
  }

  private func began() {
    isOn = true
    settle()
    changed(field.text ?? "")
  }

  private func typed() {
    changed(field.text ?? "")
    showTop()
  }

  /// What was found, and the list after it, begin below the field, wherever the rows before them were scrolled to.
  private func showTop() {
    guard let bar, let list = sequence(first: bar as UIView, next: \.superview).lazy.compactMap(\.listBelow).first
    else { return }
    list.setContentOffset(CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top), animated: false)
  }

  private func settle() {
    bar?.isHidden = !isOn
    guard let slot = isOn ? bar : row, slot.window != nil, field.superview !== slot else { return }
    slot.addSubview(field)
    slot.setNeedsLayout()
  }
}

final class ListSearchField: UISearchTextField {
  var onKeyboardTaken: (TerminalTypingView?) -> Void = { _ in }
  var onEscape: () -> Void = {}

  init() {
    super.init(frame: .zero)
    placeholder = "Search"
    font = .preferredFont(forTextStyle: .body)
    adjustsFontForContentSizeCategory = true
    accessibilityTraits.insert(.searchField)
    returnKeyType = .search
    autocorrectionType = .no
    autocapitalizationType = .none
    spellCheckingType = .no
    inlinePredictionType = .no
    smartDashesType = .no
    smartQuotesType = .no
    smartInsertDeleteType = .no
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  nonisolated deinit {}

  override var intrinsicContentSize: CGSize {
    let size = super.intrinsicContentSize
    return CGSize(width: size.width, height: max(44, size.height))
  }

  override func becomeFirstResponder() -> Bool {
    if !isFirstResponder { onKeyboardTaken(window?.typedInto) }
    return super.becomeFirstResponder()
  }

  /// A held Return would go on to whatever has the keyboard next, so a hardware one does nothing here.
  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let keys = Set(presses.compactMap(\.key?.keyCode))
    let isComposing = markedTextRange != nil
    if !isComposing, keys.contains(.keyboardEscape) {
      onEscape()
    } else if isComposing || keys.isDisjoint(with: [.keyboardReturnOrEnter, .keypadEnter]) {
      super.pressesBegan(presses, with: event)
    }
  }
}

extension UIView {
  /// The terminal below this view that has the keyboard.
  fileprivate var typedInto: TerminalTypingView? {
    if let terminal = self as? TerminalTypingView, terminal.isFirstResponder { return terminal }
    return subviews.lazy.compactMap(\.typedInto).first
  }
}

extension UIView {
  fileprivate var listBelow: UICollectionView? {
    self as? UICollectionView ?? subviews.lazy.compactMap(\.listBelow).first
  }
}
