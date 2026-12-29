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
  /// Where there is less room than its lines need, it shows fewer of them, down to one.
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
    keyboard.composeBar = view
    view.send = send
    if view.text != text { view.text = text }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposeTextView, context: Context) -> CGSize? {
    guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
    let lines = Self.mostLines(uiView.traitCollection.preferredContentSizeCategory)
    let largest = min(Self.height(ofLines: lines * (uiView.font?.lineHeight ?? 0)), highest ?? .infinity)
    let wanted = min(uiView.sizeThatFits(CGSize(width: width, height: .infinity)).height, largest)
    let least = min(Self.height(ofLines: uiView.font?.lineHeight ?? 0), wanted)
    let offered = (proposal.height ?? .infinity).rounded(.down)
    let height = givesWay ? min(wanted, max(least, offered)) : wanted
    return CGSize(width: width, height: height.rounded(.up))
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

final class ComposeTextView: UITextView {
  var send: (() -> Void)?
  var keepsItsCursorInSight = false
  private var written: Written?
  private var isScrolledAway = false

  private struct Written: Equatable {
    let size: CGSize
    let textSize: CGFloat?
    let cursor: NSRange
  }

  nonisolated deinit {}

  /// UIKit guesses the heights of lines it hasn't laid out, and with them the cursor's place and the content's height,
  /// past which nothing scrolls.
  override func layoutSubviews() {
    super.layoutSubviews()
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
