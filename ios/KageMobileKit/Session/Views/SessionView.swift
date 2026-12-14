import ComposableArchitecture
import SwiftUI

struct SessionView<Screen: View>: View {
  let store: StoreOf<MacConnectionFeature>
  let projects: StoreOf<ProjectsFeature>
  let tab: ProjectsFeature.OpenTab
  @ViewBuilder let screen: () -> Screen

  var body: some View {
    let content = SessionContent(store.state)
    ZStack {
      if content.hasScreen {
        TypingPlace(store: projects, tab: tab) {
          screen()
            .opacity(content.isLive ? 1 : 0.5)
        }
        .id(tab)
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
