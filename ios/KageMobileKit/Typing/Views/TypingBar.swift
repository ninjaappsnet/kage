import PhotosUI
import SwiftUI

/// Under the session: whether typing is unlocked, quick keys, photos, and text that is composed before it is sent.
struct TypingBar: View {
  let content: TypingContent
  @Binding var draft: String
  let actions: TypingActions
  let keyboard: TypingKeyboard
  let lockedTaps: Int

  @State private var isKeyboardUp = false

  var body: some View {
    VStack(spacing: 8) {
      if content.lock == .unlocked {
        if let reason = content.reason { TypingReason(text: reason, systemImage: "exclamationmark.triangle") }
        HStack(spacing: 8) {
          QuickKeys(isEnabled: content.isReady, press: press) {
            if isKeyboardUp { hideKeyboard }
          }
          lock
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
      } else {
        LockedTyping(content: content, lockedTaps: lockedTaps, unlock: actions.unlock)
      }
      if content.lock == .unlocked || !draft.isEmpty {
        ComposeBar(content: content, draft: $draft, actions: actions, keyboard: keyboard)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(.bar)
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
      isKeyboardUp = true
    }
    .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
      isKeyboardUp = false
    }
  }

  private var hideKeyboard: some View {
    Button("Hide Keyboard", systemImage: "keyboard.chevron.compact.down") { keyboard.putAway() }
      .labelStyle(.iconOnly)
      .buttonStyle(.bordered)
      .help("Hide the keyboard")
  }

  private var lock: some View {
    Button("Lock Typing", systemImage: "lock.open", action: actions.lock)
      .labelStyle(.iconOnly)
      .buttonStyle(.bordered)
      .help("Lock typing")
  }

  private func press(_ key: TerminalKey) { _ = actions.input(.key(key)) }
}

private struct LockedTyping: View {
  let content: TypingContent
  let lockedTaps: Int
  let unlock: () -> Void

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let layout =
      textSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
    layout {
      if content.lock == .asking {
        TypingReason(text: "Confirm it's you to type.", systemImage: "lock.fill")
        ProgressView()
          .accessibilityLabel("Unlocking typing")
      } else {
        TypingReason(text: content.reason ?? "View only. Unlock to type.", systemImage: "lock.fill")
        button
      }
    }
    .frame(minHeight: 34)
  }

  private var button: some View {
    Button("Unlock", action: unlock)
      .buttonStyle(.borderedProminent)
      .accessibilityLabel("Unlock Typing")
      .help("Unlock typing with Face ID or Touch ID")
      .phaseAnimator([1, 1.2, 1], trigger: lockedTaps) { button, scale in
        button.scaleEffect(reduceMotion ? 1 : scale)
      }
      .sensoryFeedback(.warning, trigger: lockedTaps)
      .fixedSize()
  }
}

private struct TypingReason: View {
  let text: String
  let systemImage: String

  var body: some View {
    Label(text, systemImage: systemImage)
      .font(.callout)
      .foregroundStyle(.secondary)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct QuickKey: Identifiable {
  var title: Text
  var name: String
  var key: TerminalKey

  var id: String { name }

  static let all = [
    QuickKey(title: Text("1"), name: "1", key: TerminalKey(.character("1"))),
    QuickKey(title: Text("2"), name: "2", key: TerminalKey(.character("2"))),
    QuickKey(title: Text("3"), name: "3", key: TerminalKey(.character("3"))),
    QuickKey(title: Text("Esc"), name: "Escape", key: TerminalKey(.escape)),
    QuickKey(title: Text(Image(systemName: "return")), name: "Return", key: TerminalKey(.enter)),
    QuickKey(title: Text("\u{2303}C"), name: "Control C", key: TerminalKey(.character("c"), .control)),
  ]
}

private struct QuickKeys<Trailing: View>: View {
  let isEnabled: Bool
  let press: (TerminalKey) -> Void
  @ViewBuilder let trailing: () -> Trailing

  var body: some View {
    ScrollView(.horizontal) {
      HStack(spacing: 6) {
        ForEach(QuickKey.all) { key in
          Button {
            press(key.key)
          } label: {
            key.title.monospaced()
          }
          .accessibilityLabel(key.name)
          .help("Send \(key.name) to the session")
        }
        .disabled(!isEnabled)
        trailing()
      }
      .buttonStyle(.bordered)
    }
    .scrollIndicators(.hidden)
    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
  }
}

private struct ComposeBar: View {
  static let mostPhotos = 10

  let content: TypingContent
  @Binding var draft: String
  let actions: TypingActions
  let keyboard: TypingKeyboard

  @State private var isPickingPhotos = false
  @State private var chosenPhotos: [PhotosPickerItem] = []
  @State private var sendPhotos: ([ChosenImage]) -> Void = { _ in }

  var body: some View {
    HStack(alignment: .bottom, spacing: 8) {
      photos
      ComposeField(text: $draft, keyboard: keyboard, send: canSend ? { send(pressesReturn: true) } : nil)
        .overlay(alignment: .topLeading) { prompt }
        .background(.background, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.separator) }
      send
    }
  }

  @ViewBuilder private var prompt: some View {
    if draft.isEmpty {
      Text("Message")
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  private var photos: some View {
    Button("Send Photos", systemImage: "photo") {
      sendPhotos = actions.pickPhotos()
      isPickingPhotos = true
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.bordered)
    .disabled(!canSend)
    .help("Send photos to the Mac and paste their paths")
    .photosPicker(
      isPresented: $isPickingPhotos, selection: $chosenPhotos, maxSelectionCount: Self.mostPhotos,
      selectionBehavior: .ordered, matching: .images, preferredItemEncoding: .current
    )
    .onChange(of: chosenPhotos) { _, chosen in
      guard !chosen.isEmpty else { return }
      chosenPhotos = []
      sendPhotos(chosen.map(ChosenImage.init))
    }
  }

  private var send: some View {
    Menu {
      Button("Insert Without Return", systemImage: "text.insert") { send(pressesReturn: false) }
    } label: {
      Label("Send", systemImage: "arrow.up")
    } primaryAction: {
      send(pressesReturn: true)
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderedProminent)
    .disabled(!canSend || draft.isEmpty)
    .accessibilityAction(named: "Insert Without Return") { send(pressesReturn: false) }
    .help("Send the text and press Return (⌘Return). Touch and hold to insert it without Return.")
  }

  private var canSend: Bool { content.lock == .unlocked && content.isReady }

  private func send(pressesReturn: Bool) { actions.send(&draft, pressesReturn: pressesReturn) }
}
