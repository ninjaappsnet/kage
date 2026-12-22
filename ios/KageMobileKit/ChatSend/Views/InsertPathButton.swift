import SwiftUI
import UIKit

/// Puts the path of the open file into the message, where the cursor is.
struct InsertPathButton: View {
  let path: String
  let keyboard: TypingKeyboard

  var body: some View {
    Button("Insert Path", systemImage: "text.append", action: insert)
      .labelStyle(.iconOnly)
      .buttonStyle(.bordered)
      .buttonBorderShape(.circle)
      .disabled(DevicePathInText.written(path) == nil)
      .help("Put the path of the open file into the message")
      .accessibilityHint(DevicePathInText.obstacle(of: path) ?? "Put the path of the open file into the message")
  }

  private func insert() {
    keyboard.look()
    guard keyboard.isCovered != true, let box = keyboard.composeBar else { return }
    box.unmarkText()
    let cursor = NSMaxRange(box.selectedRange)
    let before = (box.text as NSString).substring(to: cursor)
    guard let path = DevicePathInText.inserted(path, after: before) else { return }
    box.selectedRange = NSRange(location: cursor, length: 0)
    box.insertText(path)
  }
}
