import SwiftUI
import UIKit

/// The compose bar's text. It grows with what is written and keeps it as written, without smart punctuation.
struct ComposeField: UIViewRepresentable {
  static func mostLines(_ textSize: UIContentSizeCategory) -> CGFloat { textSize.isAccessibilityCategory ? 3 : 6 }

  private static let insets = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)

  static func height(ofLines lines: CGFloat) -> CGFloat { lines + insets.top + insets.bottom }

  @Binding var text: String
  let keyboard: TypingKeyboard
  var startsSentencesLarge = false
  var highest: CGFloat?
  /// Where there is less room than its lines need, it shows fewer of them, down to the first one, and none in part.
  var givesWay = false
  var isWriting: Binding<Bool>?
  /// What Command-Return does; nil while nothing can be sent.
  let send: (() -> Void)?

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> ComposeTextView {
    let view = ComposeTextView()
    view.delegate = context.coordinator
    view.font = .preferredFont(forTextStyle: .body)
    view.adjustsFontForContentSizeCategory = true
    view.backgroundColor = .clear
    view.textContainerInset = Self.insets
    view.smartQuotesType = .no
    view.smartDashesType = .no
    view.smartInsertDeleteType = .no
    view.autocapitalizationType = startsSentencesLarge ? .sentences : .none
    view.accessibilityLabel = "Message"
    view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return view
  }

  func updateUIView(_ view: ComposeTextView, context: Context) {
    context.coordinator.written = { text = $0 }
    context.coordinator.isWriting = { isWriting?.wrappedValue = $0 }
    view.keepsItsCursorInSight = isWriting != nil
    view.givesWay = givesWay
    keyboard.composeBar = view
    view.send = send
    if view.text != text { view.text = text }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposeTextView, context: Context) -> CGSize? {
    guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
    let line = uiView.font?.lineHeight ?? 0
    let lines = Self.mostLines(uiView.traitCollection.preferredContentSizeCategory)
    let usual = min(uiView.wholeHeight(width: width), Self.height(ofLines: lines * line)).rounded(.up)
    uiView.usualHeight = usual
    let wanted = min(usual, highest ?? .infinity)
    let offered = min(wanted, proposal.height ?? .infinity)
    guard givesWay, offered < usual else { return CGSize(width: width, height: wanted.rounded(.up)) }
    let whole = uiView.font?.height(ofLines: uiView.wholeLines(in: offered)) ?? 0
    return CGSize(width: width, height: min(Self.height(ofLines: whole), wanted).rounded(.up))
  }

  final class Coordinator: NSObject, UITextViewDelegate {
    var written: (String) -> Void = { _ in }
    var isWriting: (Bool) -> Void = { _ in }

    nonisolated deinit {}

    func textViewDidChange(_ textView: UITextView) { written(textView.text) }

    func textViewDidBeginEditing(_ textView: UITextView) { isWriting(true) }

    func textViewDidEndEditing(_ textView: UITextView) { isWriting(false) }
  }
}

extension UIFont {
  /// From the top of a line to the top of the next one. Where the text is large it is less than a line is high.
  private var step: CGFloat { lineHeight + leading }

  fileprivate func height(ofLines lines: Int) -> CGFloat { CGFloat(lines) * step + max(-leading, 0) }

  fileprivate func lines(in height: CGFloat) -> Int { Int((height - max(-leading, 0)) / step) }
}

final class ComposeTextView: UITextView {
  var send: (() -> Void)?
  var keepsItsCursorInSight = false
  var givesWay = false { didSet { if givesWay != oldValue { setNeedsLayout() } } }
  /// With all the lines it shows where there is room for them.
  var usualHeight: CGFloat = 0
  private var measured: Measured?
  private var written: Written?
  private var isScrolledAway = false

  private struct Measured {
    let text: String
    let width: CGFloat
    let textSize: CGFloat?
    let height: CGFloat
  }

  private struct Written: Equatable {
    let size: CGSize
    let textSize: CGFloat?
    let cursor: NSRange
  }

  nonisolated deinit {}

  /// UIKit guesses the heights of lines it hasn't laid out, and with them the cursor's place and the content's height,
  /// past which nothing scrolls.
  override func layoutSubviews() {
    let hasOtherLines = showsOnlyWholeLines()
    super.layoutSubviews()
    if hasOtherLines { textLayoutManager?.textViewportLayoutController.layoutViewport() }
    let now = Written(size: bounds.size, textSize: font?.pointSize, cursor: selectedRange)
    if now != written {
      (written, isScrolledAway) = (now, false)
      if keepsItsCursorInSight, let layout = textLayoutManager { layout.ensureLayout(for: layout.documentRange) }
    } else if isDragging || isDecelerating {
      isScrolledAway = true
    }
    guard keepsItsCursorInSight, isFirstResponder, !isScrolledAway, selectedRange.length == 0,
      let end = selectedTextRange?.end
    else { return }
    let line = caretRect(for: end)
    guard line.minY < bounds.minY || line.maxY > bounds.maxY else { return }
    contentSize.height = max(contentSize.height, line.maxY + textContainerInset.bottom)
    scrollRectToVisible(line, animated: false)
  }

  override func becomeFirstResponder() -> Bool {
    defer { setNeedsLayout() }
    return super.becomeFirstResponder()
  }

  override func resignFirstResponder() -> Bool {
    defer { setNeedsLayout() }
    return super.resignFirstResponder()
  }

  /// The height of its text with every line of it, also while it shows only the first ones.
  func wholeHeight(width: CGFloat) -> CGFloat {
    if let measured, measured.width == width, measured.textSize == font?.pointSize, measured.text == text {
      return measured.height
    }
    let shown = textContainer.maximumNumberOfLines
    if shown != 0 { textContainer.maximumNumberOfLines = 0 }
    let height = sizeThatFits(CGSize(width: width, height: .infinity)).height
    if shown != 0 { textContainer.maximumNumberOfLines = shown }
    measured = Measured(text: text, width: width, textSize: font?.pointSize, height: height)
    return height
  }

  /// How many of its lines a box of this height shows, at least one. Rounding can leave it a part of a point too low.
  fileprivate func wholeLines(in height: CGFloat) -> Int {
    max(font?.lines(in: height + 0.5 - textContainerInset.top - textContainerInset.bottom) ?? 1, 1)
  }

  /// UIKit keeps lines on the screen that no longer belong there until its viewport is laid out anew.
  private func showsOnlyWholeLines() -> Bool {
    let hasGivenWay = givesWay && !isFirstResponder && bounds.height < usualHeight - 1
    let lines = hasGivenWay ? wholeLines(in: bounds.height) : 0
    if hasGivenWay { contentOffset.y = -adjustedContentInset.top }
    guard textContainer.maximumNumberOfLines != lines else { return false }
    textContainer.maximumNumberOfLines = lines
    textContainer.lineBreakMode = lines == 0 ? .byWordWrapping : .byTruncatingTail
    return true
  }

  override var keyCommands: [UIKeyCommand]? {
    let send = UIKeyCommand(title: "Send", action: #selector(sendText), input: "\r", modifierFlags: .command)
    send.wantsPriorityOverSystemBehavior = true
    return [send] + (super.keyCommands ?? [])
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    action == #selector(sendText) ? send != nil : super.canPerformAction(action, withSender: sender)
  }

  @objc private func sendText() { send?() }
}
