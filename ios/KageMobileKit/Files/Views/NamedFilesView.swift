import ComposableArchitecture
import SwiftUI

/// What a message of Claude names, open over its chat, with the chat's message box under it.
struct NamedFilesView: View {
  let files: StoreOf<FilesFeature>
  let mac: StoreOf<MacConnectionFeature>
  @Bindable var projects: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab
  @Environment(\.dismiss) private var dismiss
  @State private var page: WritingRoom?
  @Environment(\.verticalSizeClass) private var height
  @State private var isWriting = false
  @State private var judgement = ReasonJudgement()
  @State private var top: CGFloat = 0
  @State private var titleEnds: CGFloat = 0

  var body: some View {
    VStack(spacing: 0) {
      FilesView(store: files)
        .environment(\.titleEnds) { titleEnds = $0 }
        .environment(\.isResting, projects.restingBox == tab)
        .onGeometryChange(for: CGFloat.self) {
          $0.frame(in: .global).minY
        } action: {
          top = $0
        }
      if let file = files.namedFile, projects.state.hasMessageBox(in: tab) {
        let content = OverFileContent(projects.state, over: file)
        ChatSendBar(
          notice: nil, draft: draft, canSend: content.canSend,
          onSend: { projects.send(.chatSend(.sendTapped(tab, over: file))) }, onOpenTerminal: openTerminal,
          path: files.openPath, side: side(content),
          news: { OverFileNews(content: content, actions: actions(over: file), onShowChat: { dismiss() }) }
        )
      }
    }
    .tells($page)
    .presentationSizing(.page)
    .presentationBackground(.background)
    .alert($projects.scope(state: \.alertOverNews, action: \.alert))
  }

  private var writingRoom: WritingRoom? { .of(page, below: titleEnds - top, height) }

  private func side(_ content: OverFileContent) -> MessageBoxOnItsSide {
    MessageBoxOnItsSide(
      room: writingRoom, isWriting: $isWriting, isResting: projects.restingBox == tab, reason: content.notice,
      untold: writingRoom?.hasKeyboard == true ? content.news?.text : nil,
      judgement: $judgement,
      onKeyboardPutAway: { projects.send(.messageBox(.keyboardPutAway(tab))) })
  }

  private var draft: Binding<String> {
    Binding(get: { projects.drafts[tab] ?? "" }, set: { projects.send(.draftChanged(tab, $0)) })
  }

  private func actions(over file: FilesFeature.NamedFile) -> SentMessageActions {
    SentMessageActions(
      sendAgain: { projects.send(.chatSend(.sendAgainTapped($0, over: file))) },
      remove: { projects.send(.chatSend(.removeTapped($0))) }, openTerminal: openTerminal)
  }

  private func openTerminal() { mac.send(.faceChosen(.terminal)) }
}

/// What the chat under a file would show: that Claude asks, why nothing can be sent, and the messages on their way. On
/// a phone on its side why a message came back is first, and its button stays in sight where the words scroll.
private struct OverFileNews: View {
  /// Upright what is longer scrolls, so that the file keeps its room.
  private static let tallest = 140.0

  let content: OverFileContent
  let actions: SentMessageActions
  let onShowChat: () -> Void
  @Environment(\.highestReason) private var highestReason

  var body: some View {
    VStack(spacing: 0) {
      if !content.isQuiet {
        told
          .background(.bar)
          .overlay(alignment: .top) { Divider() }
      }
    }
    .onChange(of: content.isSent) { _, isSent in
      if isSent { AccessibilityNotification.Announcement("Sent").post() }
    }
  }

  @ViewBuilder private var told: some View {
    if highestReason != nil {
      reasonFirst
        .chatWidth()
        .padding(.vertical, 10)
    } else {
      ScrollView {
        VStack(alignment: .leading, spacing: 10) {
          if let news = content.news { row(news) }
          if let notice = content.notice { reason(notice) }
          messages
        }
        .chatWidth()
        .padding(.vertical, 10)
      }
      .scrollBounceBehavior(.basedOnSize)
      .frame(maxHeight: Self.tallest)
      .fixedSize(horizontal: false, vertical: true)
    }
  }

  @ViewBuilder private var reasonFirst: some View {
    if let notice = content.notice {
      let first = reason(notice)
      let whole = VStack(alignment: .leading, spacing: 10) {
        first
        others
      }
      ViewThatFits(in: .vertical) {
        whole
        MarkedScroll { whole }.fits(whereWhole: first)
        VStack(alignment: .leading, spacing: 8) {
          MarkedScroll {
            VStack(alignment: .leading, spacing: 10) {
              ChatSendNoticeText(notice: notice).fixedSize(horizontal: false, vertical: true)
              others
            }
          }
          if notice.offersTerminal {
            openTerminal.layoutPriority(1)
          }
        }
      }
    } else {
      MarkedScroll {
        VStack(alignment: .leading, spacing: 10) { others }
      }
    }
  }

  private func reason(_ notice: ChatSendState.Notice) -> some View {
    ChatSendNotice(notice: notice, onOpenTerminal: actions.openTerminal)
  }

  private var openTerminal: some View {
    OpenTerminalButton(action: actions.openTerminal)
      .buttonStyle(.bordered)
      .controlSize(.small)
  }

  @ViewBuilder private var others: some View {
    if let news = content.news { row(news) }
    messages
  }

  @ViewBuilder private var messages: some View {
    ForEach(content.messages) { message in
      VStack(alignment: .leading, spacing: 4) {
        Text(DeviceSayText(message.text).words)
          .font(.subheadline)
          .lineLimit(1)
        SentMessageStatus(message: message, mayGoAgain: content.canSend, actions: actions)
      }
    }
    if content.isSent { note("Sent", systemImage: "checkmark") }
    if let obstacle = content.pathObstacle { note(obstacle, systemImage: "info.circle") }
  }

  private func note(_ text: String, systemImage: String) -> some View {
    Label(text, systemImage: systemImage)
      .font(.footnote)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
  }

  private func row(_ news: OverFileContent.News) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        text(news).lineLimit(1)
        Spacer(minLength: 0)
        button(news)
      }
      VStack(alignment: .leading, spacing: 8) {
        text(news).fixedSize(horizontal: false, vertical: true)
        button(news)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func text(_ news: OverFileContent.News) -> some View {
    Text(news.text)
      .font(.subheadline)
  }

  @ViewBuilder private func button(_ news: OverFileContent.News) -> some View {
    switch news {
    case .status: openTerminal
    case .asks, .otherConversation:
      Button("Show Chat", action: onShowChat)
        .buttonStyle(.bordered)
        .controlSize(.small)
        .restsWithTheBox()
        .help("Close the file and go back to the chat")
    }
  }
}
