import ComposableArchitecture
import SwiftUI

/// The first screen, and the pages that open from it.
struct SessionListView: View {
  @Bindable var store: StoreOf<ProjectsFeature>
  let isBesideASession: Bool
  @Environment(\.dynamicTypeSize) private var textSize
  @State private var search = ListSearch()

  var body: some View {
    let content = SessionListContent(store.state)
    NavigationStack(path: $store.sessionList.pages.sending(\.sessionList.pagesChanged)) {
      List(selection: Binding(get: { store.openTab }, set: open)) {
        if store.sessionList.search == nil {
          Section {
            searchSlot(.row)
              .listRowInsets(EdgeInsets())
              .listRowBackground(Color.clear)
          }
        }
        if let words = store.sessionList.search, let found = content.found {
          SearchResults(words: words, hits: found, onOpen: open)
        } else {
          sessions(content)
        }
      }
      .listSectionSpacing(.compact)
      .scrollDismissesKeyboard(.interactively)
      .safeAreaBar(edge: .top, spacing: 0) { ListSearchBar(slot: searchSlot(.bar), onCancel: search.end) }
      .navigationTitle("Sessions")
      .navigationSubtitle(content.workspace ?? "")
      .navigationBarTitleDisplayMode(textSize.isAccessibilitySize ? .inline : .automatic)
      .toolbar {
        if isBesideASession { ColumnTitle() }
        ToolbarItemGroup { buttons(content) }
      }
      .navigationDestination(for: SessionListPage.self) { page in
        switch page {
        case .allProjects: AllProjectsPage(content: content) { open(.project($0)) }
        case .chooseProject: ChooseProjectPage(content: content) { open(.project($0)) }
        case .project(let place): ProjectPage(store: store, place: place).tabCommands(store)
        }
      }
    }
    .sheet(item: $store.scope(state: \.files, action: \.files)) { files in
      FilesView(store: files).alert($store.scope(state: \.alertOverNews, action: \.alert))
        .gone(onceLocked: !store.isAllowed)
    }
    .tabCommands(store)
    .modifier(WorktreeNews(store: store))
    .pushSettings(store)
    .navigationSplitViewColumnWidth(360)
  }

  @ViewBuilder private func buttons(_ content: SessionListContent) -> some View {
    if !content.workspaces.isEmpty { WorkspaceMenu(store: store, content: content) }
    UnreadButton(store: store)
    if content.offersNewConversation { NewConversationButton(onTap: chooseProject) }
  }

  @ViewBuilder private func sessions(_ content: SessionListContent) -> some View {
    UnreadProblemRow(store: store)
    needsYou(content)
    if content.macs.count > 1, let quiet = content.quiet {
      Section { QuietNote(text: quiet, onStart: chooseProject) }
    }
    ForEach(content.macs) { mac in
      MacSection(
        store: store, mac: mac, quiet: content.macs.count == 1 ? content.quiet : nil, onStart: chooseProject)
      ForEach(mac.shownProjects) { project in
        Section {
          ForEach(project.others, content: row)
        } header: {
          ProjectHeading(project: project) { open(.project(project.place)) }
        }
      }
    }
    Section {
      Button {
        open(.allProjects)
      } label: {
        PageLink(title: "All Projects", note: content.projectCount.formatted())
      }
      .foregroundStyle(.primary)
      .accessibilityLabel("All Projects, \(content.projectCount)")
      .help("Show every project of your Macs")
      Button("Add Mac", systemImage: "desktopcomputer") { store.send(.addMacTapped) }
        .help("Pair with another Mac")
    }
  }

  @ViewBuilder private func needsYou(_ content: SessionListContent) -> some View {
    if !content.needsYou.isEmpty || content.needsYouElsewhere > 0 {
      Section {
        ForEach(content.needsYou, content: row)
        if content.needsYouElsewhere > 0 {
          Button("\(content.needsYouElsewhere) more in other workspaces") {
            store.send(.sessionList(.workspaceChosen(nil)))
          }
          .foregroundStyle(Color.accentColor)
          .help("Show all workspaces")
        }
      } header: {
        Text("Needs You")
          .font(.title3.bold())
          .foregroundStyle(Color.primary)
      }
    }
  }

  private func row(_ session: ListedSession) -> some View {
    SessionRow(session: session, isOpen: store.openTab == session.id)
      .tag(session.id)
      .tabRowActions(session.tab)
      .swipeActions(edge: .leading) {
        Button("Project", systemImage: "folder") { open(.project(session.place)) }
          .tint(.blue)
          .help("Show \(session.project)")
      }
  }

  private func chooseProject() { store.send(.sessionList(.pagesChanged([.chooseProject]))) }

  private func searchSlot(_ place: ListSearch.Place) -> ListSearchSlot {
    ListSearchSlot(search: search, place: place, words: store.sessionList.search) {
      store.send(.sessionList(.searchChanged($0)))
    }
  }

  private func open(_ tab: ProjectsFeature.OpenTab?) {
    if let tab { search.putAway(forShownSession: tab == store.openTab) }
    store.send(.tabOpened(tab))
  }

  private func open(_ result: SearchResult) {
    if case .session(let tab) = result { open(tab) } else { search.putAway() }
    store.send(.sessionList(.resultOpened(result)))
  }

  private func open(_ page: SessionListPage) {
    store.send(.sessionList(.pagesChanged(store.sessionList.pages + [page])))
  }
}

private struct ProjectHeading: View {
  let project: ProjectSessions
  let onOpen: () -> Void

  var body: some View {
    Button(action: onOpen) {
      PageLink(title: project.name, note: project.worktrees, isHeading: true)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(project.spoken)
    .accessibilityAddTraits(.isHeader)
    .help("Show the worktrees of \(project.name)")
  }
}

struct QuietNote: View {
  let text: String
  let onStart: () -> Void

  var body: some View {
    VStack(spacing: 8) {
      Text("No Sessions")
        .font(.headline)
      Text(text)
        .font(.subheadline)
        .foregroundStyle(.secondary)
      Button("New Conversation", action: onStart)
        .buttonStyle(.bordered)
        .help("Choose a project for a new conversation")
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity)
    .padding(.vertical, 12)
  }
}

private struct WorkspaceMenu: View {
  let store: StoreOf<ProjectsFeature>
  let content: SessionListContent

  var body: some View {
    let isFiltered = content.workspace != nil
    Menu {
      Picker(
        "Workspace",
        selection: Binding(
          get: { content.workspace }, set: { store.send(.sessionList(.workspaceChosen($0))) })
      ) {
        Text("All Workspaces").tag(String?.none)
        ForEach(content.workspaces, id: \.self) { Text($0).tag(String?.some($0)) }
      }
      .pickerStyle(.inline)
    } label: {
      Label(
        "Workspace", systemImage: "line.3.horizontal.decrease" + (isFiltered ? ".circle.fill" : ""))
    }
    .accessibilityValue(content.workspace ?? "All")
    .help("Show the sessions of one workspace")
  }
}

/// The title in the iPad's column. Beside three buttons the bar would cut its own title at larger text sizes, and
/// iPadOS draws no large one there, so this one keeps the ordinary size, which fits.
private struct ColumnTitle: ToolbarContent {
  var body: some ToolbarContent {
    ToolbarItem(placement: .title) {
      Text("Sessions")
        .font(.headline)
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityAddTraits(.isHeader)
    }
  }
}
