import PhotosUI
import SwiftUI

/// Under the session: why typing is off with the way back, or quick keys, photos, and text that is composed before it
/// is sent.
struct TypingBar: View {
  let content: TypingContent
  @Binding var draft: String
  let actions: TypingActions
  let keyboard: TypingKeyboard
  let tapsWhileOff: Int

  @State private var isKeyboardUp = false
  @State private var isWriting = false

  var body: some View {
    VStack(spacing: 8) {
      if content.isOn {
        if let reason = content.reason { TypingReason(text: reason, systemImage: "exclamationmark.triangle") }
        HStack(spacing: 6) {
          QuickKeys(isEnabled: content.isReady, press: press) {
            if isKeyboardUp { hideKeyboard }
          }
          lock
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
      } else {
        TypingOff(content: content, taps: tapsWhileOff, begin: actions.begin) {
          if isKeyboardUp { hideKeyboard }
          if content.lock == .unlocked { lock }
        }
      }
      if let problem = content.inputProblem { NotTyped(reason: problem).layoutPriority(-1) }
      if content.isOn || !draft.isEmpty {
        ComposeBar(content: content, draft: $draft, actions: actions, keyboard: keyboard, isWriting: $isWriting)
          .layoutPriority(isWriting ? 0 : -2)
          .onDisappear { isWriting = false }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(.bar)
    .onChange(of: content.inputProblem) { _, problem in
      if let problem { AccessibilityNotification.Announcement(problem).post() }
    }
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

private struct TypingOff<Trailing: View>: View {
  private struct Says {
    var title: String
    var detail: String?
    var systemImage: String
  }

  private struct Offer {
    var title: String
    var name: String
    var help: String
  }

  let content: TypingContent
  let taps: Int
  let begin: () -> Void
  @ViewBuilder let trailing: () -> Trailing

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.horizontalSizeClass) private var width

  var body: some View {
    let layout =
      textSize.isAccessibilitySize || (content.rest == .refused && width == .compact)
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
    layout {
      if content.lock == .asking {
        TypingReason(text: "Confirm it's you to type.", systemImage: "lock.fill")
        ProgressView()
          .accessibilityLabel("Unlocking typing")
      } else {
        TypingReason(text: says.title, detail: says.detail, systemImage: says.systemImage)
        HStack(spacing: 8) {
          button
          trailing()
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
      }
    }
    .frame(minHeight: 34)
  }

  private var says: Says {
    switch content.rest {
    case nil: Says(title: "Typing is locked.", detail: content.reason, systemImage: "lock.fill")
    case .paused: Says(title: "Typing is paused.", detail: content.reason, systemImage: "pause.circle")
    case .refused:
      Says(title: content.reason ?? "Typing is off for this device.", systemImage: "exclamationmark.triangle")
    }
  }

  private var offer: Offer {
    switch content.rest {
    case nil: Offer(title: "Unlock", name: "Unlock Typing", help: "Unlock typing with Face ID or Touch ID")
    case .paused: Offer(title: "Resume", name: "Resume Typing", help: "Connect to the Mac for typing again")
    case .refused: Offer(title: "Try Again", name: "Try Again", help: "Ask the Mac again whether this device may type")
    }
  }

  private var button: some View {
    Button(offer.title, action: begin)
      .buttonStyle(.borderedProminent)
      .accessibilityLabel(offer.name)
      .help(offer.help)
      .phaseAnimator([1, 1.2, 1], trigger: taps) { button, scale in
        button.scaleEffect(reduceMotion ? 1 : scale)
      }
      .sensoryFeedback(.warning, trigger: taps)
      .fixedSize()
  }
}

private struct TypingReason: View {
  let text: String
  var detail: String?
  let systemImage: String

  var body: some View {
    Label {
      VStack(alignment: .leading, spacing: 2) {
        Text(text)
          .font(.callout)
        if let detail {
          Text(detail)
            .font(.footnote)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    } icon: {
      Image(systemName: systemImage)
        .font(.callout)
    }
    .foregroundStyle(.secondary)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// Where it gets less room than its words need, as over a keyboard in large text, they scroll.
private struct NotTyped: View {
  let reason: String

  @ScaledMetric(relativeTo: .callout) private var leastHeight: CGFloat = 30
  @State private var flashes = 0

  var body: some View {
    let words = TypingReason(text: reason, systemImage: "exclamationmark.triangle")
    ViewThatFits(in: .vertical) {
      words
      ScrollView { words }
        .onScrollGeometryChange(for: Bool.self) {
          $0.contentSize.height > $0.containerSize.height
        } action: { _, scrolls in
          if scrolls { flashes += 1 }
        }
        .scrollIndicatorsFlash(trigger: flashes)
        .frame(minHeight: leastHeight)
    }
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
      HStack(spacing: 4) {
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
  @Binding var isWriting: Bool

  @State private var isPickingPhotos = false
  @State private var chosenPhotos: [PhotosPickerItem] = []
  @State private var sendPhotos: ([ChosenImage]) -> Void = { _ in }

  var body: some View {
    HStack(alignment: .bottom, spacing: 8) {
      photos
      ComposeBox(
        text: $draft, prompt: "Message", keyboard: keyboard, givesWay: !isWriting, isWriting: $isWriting,
        send: canSend ? { send(pressesReturn: true) } : nil)
      send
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

  private var canSend: Bool { content.isReady }

  private func send(pressesReturn: Bool) { actions.send(&draft, pressesReturn: pressesReturn) }
}
