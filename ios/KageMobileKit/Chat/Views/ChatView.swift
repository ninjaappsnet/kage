import ComposableArchitecture
import SwiftUI

/// The chat of the tab on screen.
struct ChatView: View {
  let store: StoreOf<MacConnectionFeature>
  @Bindable var projects: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab

  @State private var isMessageBoxAway = false
  @State private var room = CardRoom()
  @State private var page: WritingRoom?
  @State private var isWriting = false
  @State private var statusHeight: CGFloat = 0
  @State private var waitingHeight: CGFloat = 0
  @State private var judgement = ReasonJudgement()
  @Environment(\.dynamicTypeSize) private var text
  @Environment(\.verticalSizeClass) private var height

  var body: some View {
    let content = ChatContent(store.state, in: projects.state, tab).with(messages)
    VStack(spacing: 0) {
      ChatAnswerRoom {
        place(content)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .environment(\.isResting, isResting)
        ChatAnswerSlot(
          projects: projects, tab: tab, tellsOfWaiting: !content.tellsOfStart,
          saysPlanAnswer: content.planLine == .bar, waitingGives: way($waitingHeight), isResting: isResting,
          onOpenTerminal: openTerminal)
      }
      .tellsWhetherItsRoomIsLow()
      .background { CardRoomView(room: room) }
      .environment(\.cardRoom, room)
      if let status = content.status {
        ChatStatusBar(status: status, isLast: !projects.state.hasMessageBox(in: tab), onOpenTerminal: openTerminal)
          .environment(\.isResting, isResting)
          .gives(way($statusHeight))
      }
      if projects.state.hasMessageBox(in: tab) {
        ChatSendBar(
          notice: notice, draft: draft, canSend: projects.state.canSendMessage(in: tab),
          onSend: { projects.send(.chatSend(.sendTapped(tab))) }, onOpenTerminal: openTerminal,
          onCoverChanged: { projects.send(.chatStart(.coverChanged(tab, $0))) }, side: side(content),
          news: { EmptyView() }
        )
        .away(isMessageBoxAway)
        .layoutPriority(!hasACard || isOverTheKeyboard && isWriting ? 1 : 0)
      }
    }
    .tells($page)
    .onPreferenceChange(CardFieldNeedsTheRoom.self) { isAway in
      if isMessageBoxAway, !isAway { projects.send(.messageBox(.keyboardPutAway(tab))) }
      isMessageBoxAway = isAway
    }
    .navigationTitle(content.title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      TabFaceSwitch(store: store)
      SessionTabMenu(isListed: store.viewedTab != nil) { projects.send(.tabs(.closeTapped(tab))) }
    }
    .sheet(item: $projects.scope(state: \.named, action: \.named)) {
      NamedFilesView(files: $0, mac: store, projects: projects, tab: tab)
        .gone(onceLocked: !projects.isAllowed)
    }
  }

  @ViewBuilder private func place(_ content: ChatContent) -> some View {
    switch content.place {
    case .lines:
      ChatLines(
        store: store.scope(state: \.chat, action: \.chat), lines: content.lines, hasOlder: content.hasOlder,
        reachesUnder: content.status == nil && !projects.state.hasMessageBox(in: tab) ? .all : [.top, .horizontal],
        isJumpAway: isOverTheKeyboard, isResting: { projects.restingBox == tab }, sent: sentActions,
        onOpenFile: open, onOpenTerminal: openTerminal)
    case .loading:
      ProgressView("Loading the chat…")
    case .starting(let reason):
      ChatStartingView(
        reason: reason,
        sendsWhenReady: projects.chatStart.start(of: tab)?.isWaiting == true,
        onOpenTerminal: content.offersTerminalAtStart ? { openTerminal() } : nil)
    case .empty:
      ContentUnavailableView("No messages yet.", systemImage: "bubble.left.and.text.bubble.right")
    case .unavailable(let reason):
      ContentUnavailableView {
        Label("No Chat", systemImage: "exclamationmark.bubble")
      } description: {
        Text(reason)
      } actions: {
        OpenTerminalButton(action: openTerminal)
          .buttonStyle(.borderedProminent)
      }
    }
  }

  private var hasACard: Bool { projects.chatAnswer.card(in: tab) != nil }

  private var writingRoom: WritingRoom? { .of(page, height) }

  private var isOverTheKeyboard: Bool { writingRoom?.hasKeyboard == true }

  private var isReasonAlone: Bool {
    guard let writingRoom, let notice, !hasACard else { return false }
    let reason = writingRoom.taken(by: judgement.whole, saying: notice)
    return reason > 0 && reason + statusHeight + waitingHeight > writingRoom.highestReason(text)
  }

  /// In the largest texts a phone on its side has room for the card, the reason and the message box alone.
  private var isReasonBesideACard: Bool { writingRoom != nil && notice != nil && hasACard && text.isAccessibilitySize }

  private var isResting: Bool { projects.restingBox == tab }

  private func way(_ height: Binding<CGFloat>) -> GivingWay {
    GivingWay(
      isAway: isMessageBoxAway || isOverTheKeyboard || isReasonAlone || isReasonBesideACard,
      isBesideAReason: writingRoom != nil && notice != nil && !hasACard, height: height)
  }

  private func side(_ content: ChatContent) -> MessageBoxOnItsSide {
    MessageBoxOnItsSide(
      room: writingRoom, isWriting: $isWriting, isResting: isResting, isBesideACard: hasACard,
      isBesideALiveCard: projects.chatAnswer.card(in: tab)?.isLive == true,
      untold: isOverTheKeyboard || isReasonAlone || isReasonBesideACard ? toldAboveTheBox(content) : nil,
      others: statusHeight + waitingHeight, isReasonAlone: isReasonAlone, judgement: $judgement,
      onKeyboardPutAway: { projects.send(.messageBox(.keyboardPutAway(tab))) })
  }

  /// What the status line and the bar of what Claude waits for say, in the app's words.
  private func toldAboveTheBox(_ content: ChatContent) -> String? {
    let waiting = content.tellsOfStart ? nil : projects.chatAnswer.waiting(in: tab)
    let waits = waiting?.told(withPlanAnswer: content.planLine == .bar) ?? []
    let words = [content.status?.text].compactMap(\.self) + waits
    return words.isEmpty ? nil : words.joined(separator: " ")
  }

  private var draft: Binding<String> {
    Binding(get: { projects.drafts[tab] ?? "" }, set: { projects.send(.draftChanged(tab, $0)) })
  }

  private var notice: ChatSendState.Notice? { projects.chatSend.notices[tab] }

  private var messages: [ChatLine] {
    let mayGoAgain = projects.state.canSendMessage(in: tab)
    return projects.chatSend.messages(in: tab).map { ChatLine($0, mayGoAgain: mayGoAgain) }
  }

  private var sentActions: SentMessageActions {
    SentMessageActions(
      sendAgain: { projects.send(.chatSend(.sendAgainTapped($0))) },
      remove: { projects.send(.chatSend(.removeTapped($0))) }, openTerminal: openTerminal)
  }

  private func openTerminal() { store.send(.faceChosen(.terminal)) }

  private func open(_ line: ChatLine.ID, _ file: ChatFile) {
    guard let named = projects.withState({ $0.file(file.path, namedBy: line) }) else { return }
    projects.send(.namedFileTapped(named))
  }
}

/// Switches the tab between its chat and its terminal.
struct TabFaceSwitch: ToolbarContent {
  let store: StoreOf<MacConnectionFeature>

  var body: some ToolbarContent {
    ToolbarItem(placement: .primaryAction) {
      if store.state.canSwitchFace {
        if store.face == .chat {
          Button("Show Terminal", systemImage: "terminal") { store.send(.faceChosen(.terminal)) }
            .help("Show the terminal this chat runs in")
        } else {
          Button("Show Chat", systemImage: "bubble.left.and.text.bubble.right") { store.send(.faceChosen(.chat)) }
            .help("Show this session as a chat")
        }
      }
    }
  }
}

struct OpenTerminalButton: View {
  let action: () -> Void

  var body: some View {
    Button("Open Terminal", action: action)
      .restsWithTheBox()
      .help("Show the terminal this chat runs in")
  }
}

private struct ChatStatusBar: View {
  let status: ChatContent.Status
  /// Nothing else is under it.
  let isLast: Bool
  let onOpenTerminal: () -> Void

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        text
        Spacer(minLength: 0)
        button
      }
      VStack(alignment: .leading, spacing: 8) {
        text
        button
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .chatWidth()
    .padding(.vertical, 10)
    .background(.bar, ignoresSafeAreaEdges: isLast ? .bottom : [])
    .overlay(alignment: .top) { Divider() }
  }

  private var text: some View {
    HStack(spacing: 8) {
      if status.isWorking { ProgressView().controlSize(.small) }
      Text(status.text)
        .font(.subheadline)
        .foregroundStyle(status.offersTerminal ? .primary : .secondary)
    }
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder private var button: some View {
    if status.offersTerminal, !status.leavesTerminalToPlan {
      OpenTerminalButton(action: onOpenTerminal)
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
  }
}

extension View {
  /// The width of a line that is easy to read, in the middle of a wide screen.
  func chatWidth() -> some View {
    padding(.horizontal, 16)
      .frame(maxWidth: 720, alignment: .leading)
      .frame(maxWidth: .infinity)
  }
}
