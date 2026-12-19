import ComposableArchitecture
import SwiftUI

struct SessionView<Screen: View>: View {
  let store: StoreOf<MacConnectionFeature>
  let projects: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab
  @ViewBuilder let screen: () -> Screen

  @State private var room: TerminalSize?

  var body: some View {
    let content = SessionContent(store.state)
    ZStack {
      if content.hasScreen {
        TypingPlace(store: projects, tab: tab, room: $room) {
          screen()
            .opacity(content.isLive ? 1 : 0.5)
        }
        .id(tab)
      } else if let start = TabStartContent(store.state, projects.tabs, tab: tab.tab) {
        StartTabNotice(content: start) { projects.send(.tabs(.startTapped(tab))) }
      } else if let notice = content.notice {
        SessionNotice(notice: notice)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .safeAreaInset(edge: .top) {
      if content.hasScreen, let notice = content.notice {
        SessionNotice(notice: notice)
          .frame(maxWidth: .infinity)
          .padding(8)
          .background(.bar)
      }
    }
    .navigationTitle(content.title)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      TabFaceSwitch(store: store)
      SessionTabMenu(isListed: store.viewedTab != nil, fit: fit) { projects.send(.tabs(.closeTapped(tab))) }
    }
  }

  private var fit: SessionTabMenu.Fit {
    let typing = TypingContent(projects.typing)
    let mayAsk = projects.typing.surroundings.shown != nil && typing.lock != .asking && typing.rest != .refused
    return SessionTabMenu.Fit(isPossible: mayAsk && room != nil) {
      if let room { projects.send(.tabs(.fitTapped(tab, room))) }
    }
  }
}

private struct SessionNotice: View {
  let notice: SessionContent.Notice

  var body: some View {
    HStack(spacing: 8) {
      if notice.isWorking { ProgressView() }
      Text(notice.text)
        .font(.callout)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
  }
}
