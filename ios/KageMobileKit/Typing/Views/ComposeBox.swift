import SwiftUI

/// The round box a message is written in.
struct ComposeBox: View {
  @Binding var text: String
  let prompt: String
  let keyboard: TypingKeyboard
  var startsSentencesLarge = false
  /// The box is no higher, and the line being typed stays in sight in it.
  var highest: CGFloat?
  var givesWay = false
  var isWriting: Binding<Bool>?
  let send: (() -> Void)?

  var body: some View {
    ComposeField(
      text: $text, keyboard: keyboard, startsSentencesLarge: startsSentencesLarge, highest: highest,
      givesWay: givesWay, isWriting: isWriting, send: send
    )
    .overlay(alignment: .topLeading) {
      if text.isEmpty {
        Text(prompt)
          .foregroundStyle(.tertiary)
          .padding(.horizontal, 9)
          .padding(.vertical, 8)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .background(.background, in: .rect(cornerRadius: 18))
    .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.separator) }
  }
}
