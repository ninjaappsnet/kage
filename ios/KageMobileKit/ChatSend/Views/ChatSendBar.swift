import SwiftUI

/// Under a chat: the box its messages are written in, and why the last one came back to it.
struct ChatSendBar<News: View>: View {
  let notice: ChatSendState.Notice?
  @Binding var draft: String
  let canSend: Bool
  let onSend: () -> Void
  let onOpenTerminal: () -> Void
  var onCoverChanged: (Bool) -> Void = { _ in }
  /// Of the file that is open over the chat.
  var path: String?
  let side: MessageBoxOnItsSide
  /// What a file would hide of its chat, in a bar of its own above this one.
  @ViewBuilder let news: News

  @State private var keyboard = TypingKeyboard()
  @State private var passes: MainLoopPasses?
  @State private var box: CGFloat = 0
  @State private var above: CGFloat = 0
  @State private var isReasonAway = false
  @Environment(\.dynamicTypeSize) private var text

  var body: some View {
    VStack(spacing: 0) {
      if path != nil {
        news
          .disabled(side.isResting)
          .standsWhole(standing(side.reason), onNoRoom: putKeyboardAway)
      }
      writing
    }
  }

  private var writing: some View {
    VStack(alignment: .leading, spacing: 0) {
      if let notice {
        ChatSendNotice(notice: notice, onOpenTerminal: onOpenTerminal, scrolls: true)
          .padding(.bottom, 10)
          .disabled(side.isResting)
          .standsWhole(standing(notice), onNoRoom: putKeyboardAway)
      }
      HStack(alignment: .bottom, spacing: 8) {
        if let path { InsertPathButton(path: path, keyboard: keyboard).disabled(side.isResting) }
        ComposeBox(
          text: $draft, prompt: "Message Claude", keyboard: keyboard, startsSentencesLarge: true,
          highest: side.room?.highestBox(text, under: under), isWriting: side.$isWriting,
          send: mayGo ? { sendUnlessCovered() } : nil)
        Button("Send", systemImage: "arrow.up", action: onSend)
          .labelStyle(.iconOnly)
          .fontWeight(.semibold)
          .buttonStyle(.borderedProminent)
          .buttonBorderShape(.circle)
          .disabled(!mayGo)
          .help(help)
      }
      .dynamicTypeSize(...(side.room?.largestText ?? .accessibility5))
      .onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        box = $0
      }
      .layoutPriority(1)
    }
    .chatWidth()
    .padding(.vertical, margin)
    .background(.bar, ignoresSafeAreaEdges: .bottom)
    .overlay(alignment: .top) { Divider() }
    .onAppear {
      keyboard.coverChanged = onCoverChanged
      passes = MainLoopPasses { [keyboard] in keyboard.look() }
    }
    .onDisappear {
      passes = nil
      side.isWriting = false
    }
    .onChange(of: notice) { _, notice in
      if notice == nil { (above, isReasonAway) = (0, false) }
      if let notice { AccessibilityNotification.Announcement(notice.text).post() }
    }
    .onChange(of: leavesTheOthersNoRoom, initial: true) { side.isReasonAlone = $1 }
  }

  /// The status line and what Claude waits for don't stand whole beside the reason together.
  private var leavesTheOthersNoRoom: Bool {
    guard let room = side.room, notice != nil, !side.isBesideACard else { return false }
    return above > 0 && above + side.others > room.highestReason(text)
  }

  /// What it takes of the message box's room.
  private var under: CGFloat { above > 0 && !leavesTheOthersNoRoom ? above + side.others : above }

  private var margin: CGFloat { side.room?.margin(text) ?? WritingRoom.margin }

  private func standing(_ reason: ChatSendState.Notice?) -> StandingAbove {
    StandingAbove(
      room: side.room, reason: reason, box: box + 2 * margin, isWriting: side.isWriting,
      isBesideACard: side.isBesideACard, height: $above, isAway: $isReasonAway)
  }

  /// What stood where the keys were takes no tap for a moment.
  private func putKeyboardAway() {
    side.onKeyboardPutAway()
    keyboard.putAway()
  }

  /// Says what is away.
  private var help: String {
    let reason = isReasonAway ? (notice ?? side.reason)?.text : nil
    return [reason, side.untold, "Send the message to Claude (⌘Return)"].compactMap(\.self).joined(separator: " ")
  }

  private func sendUnlessCovered() {
    keyboard.look()
    if keyboard.isCovered != true { onSend() }
  }

  private var mayGo: Bool { canSend && !side.isResting && !draft.allSatisfy(\.isWhitespace) }
}

/// What a message box knows about the page it is on, for a phone on its side.
struct MessageBoxOnItsSide {
  var room: WritingRoom?
  @Binding var isWriting: Bool
  /// The app put the keyboard away a moment ago.
  var isResting = false
  var isBesideACard = false
  /// Why a message came back, where the news above the box say it.
  var reason: ChatSendState.Notice?
  /// The words that are away.
  var untold: String?
  /// How high the status line and what Claude waits for are together.
  var others: CGFloat = 0
  @Binding var isReasonAlone: Bool
  let onKeyboardPutAway: () -> Void
}

struct ChatSendNoticeText: View {
  let notice: ChatSendState.Notice

  var body: some View {
    Label {
      Text(notice.text)
    } icon: {
      Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
    }
    .font(.subheadline)
  }
}

struct ChatSendNotice: View {
  let notice: ChatSendState.Notice
  /// Nil where there is no terminal to open.
  let onOpenTerminal: (() -> Void)?
  /// Where it gets less room than its words need, as over a keyboard in large text, they scroll above the button.
  var scrolls = false
  @Environment(\.highestReason) private var highestReason

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        text.lineLimit(1)
        Spacer(minLength: 0)
        button
      }
      VStack(alignment: .leading, spacing: 8) {
        words
        button.layoutPriority(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private var words: some View {
    let whole = text.fixedSize(horizontal: false, vertical: true)
    if highestReason != nil {
      MarkedScroll { whole }
    } else if scrolls {
      ViewThatFits(in: .vertical) {
        whole
        ScrollView { whole.frame(maxWidth: .infinity, alignment: .leading) }
      }
    } else {
      whole
    }
  }

  private var text: some View { ChatSendNoticeText(notice: notice) }

  @ViewBuilder private var button: some View {
    if notice.offersTerminal, let onOpenTerminal {
      OpenTerminalButton(action: onOpenTerminal)
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
  }
}
