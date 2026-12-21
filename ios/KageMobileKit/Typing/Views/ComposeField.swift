import SwiftUI
import UIKit

/// The compose bar's text. It grows with what is written and keeps it as written, without smart punctuation.
struct ComposeField: UIViewRepresentable {
  static func mostLines(_ textSize: UIContentSizeCategory) -> CGFloat { textSize.isAccessibilityCategory ? 3 : 6 }

  @Binding var text: String
  let keyboard: TypingKeyboard
  var startsSentencesLarge = false
  /// What Command-Return does; nil while nothing can be sent.
  let send: (() -> Void)?

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> ComposeTextView {
    let view = ComposeTextView()
    view.delegate = context.coordinator
    view.font = .preferredFont(forTextStyle: .body)
    view.adjustsFontForContentSizeCategory = true
    view.backgroundColor = .clear
    view.textContainerInset = UIEdgeInsets(top: 8, left: 4, bottom: 8, right: 4)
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
    keyboard.composeBar = view
    view.send = send
    if view.text != text { view.text = text }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: ComposeTextView, context: Context) -> CGSize? {
    guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
    let insets = uiView.textContainerInset
    let lines = Self.mostLines(uiView.traitCollection.preferredContentSizeCategory)
    let largest = lines * (uiView.font?.lineHeight ?? 0) + insets.top + insets.bottom
    let height = uiView.sizeThatFits(CGSize(width: width, height: .infinity)).height
    return CGSize(width: width, height: min(height, largest).rounded(.up))
  }

  final class Coordinator: NSObject, UITextViewDelegate {
    var written: (String) -> Void = { _ in }

    nonisolated deinit {}

    func textViewDidChange(_ textView: UITextView) { written(textView.text) }
  }
}

final class ComposeTextView: UITextView {
  var send: (() -> Void)?

  nonisolated deinit {}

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
