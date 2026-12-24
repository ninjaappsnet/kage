#if DEBUG
import ComposableArchitecture
import SwiftUI

/// Throwaway: what waits on top, below it Mac, project and its sessions in a fixed order.
struct ProjectListPrototype: View {
  static let isOn = ProcessInfo.processInfo.environment["KageListPrototype"] == "1"
  static let showsSubagents = ProcessInfo.processInfo.environment["KageListSubagents"] == "1"
  static let allWorkspaces = ""

  @Bindable var store: StoreOf<ProjectsFeature>
  @State private var unfolded: Set<ProjectsFeature.OpenTab> = []
  private var workspace: String { store.sessionList.workspace }
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    let content = SessionList(store.state, workspace: workspace)
    NavigationStack(path: Binding(get: { store.sessionList.path }, set: { store.send(.sessionList(.pathChanged($0))) })) {
      List(selection: $store.openTab.sending(\.tabOpened)) {
        waiting(content)
        if content.isQuiet { quiet }
        ForEach(content.macs) { mac in
          MacHeading(store: store, mac: mac, isFolded: content.macs.count > 1 ? fold(mac.id) : nil)
          if !store.sessionList.folded.contains(mac.id) { projects(mac) }
        }
        Section {
          Button { open(.projects) } label: { Way(title: "All Projects", note: content.projectCount.formatted()) }
            .foregroundStyle(.primary)
            .accessibilityLabel("All \(content.projectCount) projects")
          Button("Add Mac", systemImage: "desktopcomputer") { store.send(.addMacTapped) }
        }
      }
      .listSectionSpacing(.compact)
      .navigationTitle("Sessions")
      .navigationSubtitle(workspace)
      .navigationBarTitleDisplayMode(textSize.isAccessibilitySize ? .inline : .automatic)
      .toolbar { toolbar(content) }
      .navigationDestination(for: ListPage.self) { page in
        switch page {
        case .projects: ProjectsPage(content: content, title: "All Projects", subtitle: workspace, onOpen: { open(.project($0)) })
        case .project(let place): ProjectPage(store: store, place: place).tabCommands(store)
        }
      }
    }
    .sheet(item: $store.scope(state: \.files, action: \.files)) { files in
      FilesView(store: files).alert($store.scope(state: \.alertOverNews, action: \.alert))
    }
    .tabCommands(store)
    .modifier(WorktreeNews(store: store))
    .pushSettings(store)
    .navigationSplitViewColumnWidth(360)
  }

  @ToolbarContentBuilder private func toolbar(_ content: SessionList) -> some ToolbarContent {
    if !content.workspaces.isEmpty {
      ToolbarItem {
        Menu {
          Picker("Workspace", selection: Binding(get: { workspace }, set: { store.send(.sessionList(.workspaceChosen($0))) })) {
            Text("All Workspaces").tag(Self.allWorkspaces)
            ForEach(content.workspaces, id: \.self) { Text($0).tag($0) }
          }
          .pickerStyle(.inline)
        } label: {
          Label(
            "Workspace",
            systemImage: workspace.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityValue(workspace.isEmpty ? "All" : workspace)
      }
    }
    if content.unread > 0 {
      ToolbarItem {
        Button("Unread, \(content.unread)", systemImage: "bell.badge") { store.send(.unread(.shownChanged(true))) }
      }
    }
  }

  @ViewBuilder private func waiting(_ content: SessionList) -> some View {
    if !content.waiting.isEmpty || content.waitingElsewhere > 0 {
      Section {
        ForEach(content.waiting) { row($0, isWaiting: true) }
        if content.waitingElsewhere > 0 {
          Button("\(content.waitingElsewhere) more in other workspaces") { store.send(.sessionList(.workspaceChosen(Self.allWorkspaces))) }
            .foregroundStyle(Color.accentColor)
        }
      } header: {
        Text("Needs You").font(.title3.bold()).foregroundStyle(Color.primary)
      }
    }
  }

  private var quiet: some View {
    Section {
      VStack(spacing: 12) {
        Text("No Sessions").font(.headline)
        Text(workspace.isEmpty ? "No agent is running on your Macs." : "No agent is running in \(workspace).")
          .font(.subheadline).foregroundStyle(.secondary)
        if workspace.isEmpty { Text("Open a project to start Claude there.").font(.subheadline).foregroundStyle(.secondary) }
      }
      .multilineTextAlignment(.center)
      .frame(maxWidth: .infinity)
      .padding(.vertical, 12)
    }
  }

  private func projects(_ mac: SessionList.Mac) -> some View {
    ForEach(mac.active) { project in
      Section {
        ForEach(project.sessions) { row($0, isWaiting: false) }
      } header: {
        Button { open(.project(project.place)) } label: {
          Way(title: project.name, note: project.worktrees > 1 ? "\(project.worktrees) worktrees" : nil, isHeading: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
          project.worktrees > 1 ? "\(project.name), show all \(project.worktrees) worktrees" : "\(project.name), show project")
        .accessibilityAddTraits(.isHeader)
      }
    }
  }

  private func row(_ session: SessionList.Session, isWaiting: Bool) -> some View {
    SessionRow(
      session: session, isWaiting: isWaiting,
      isOpen: store.openTab == session.id && UIDevice.current.userInterfaceIdiom == .pad,
      isUnfolded: Binding(
        get: { unfolded.contains(session.id) },
        set: { shown in withAnimation { _ = shown ? unfolded.insert(session.id).inserted : unfolded.remove(session.id) != nil } })
    )
    .tag(session.id)
    .tabRowActions(session.tab)
    .swipeActions(edge: .leading) { Button("Project", systemImage: "folder") { open(.project(session.place)) }.tint(.blue) }
  }

  private func open(_ page: ListPage) { store.send(.sessionList(.pathChanged(store.sessionList.path + [page]))) }

  private func fold(_ id: PairedMac.ID) -> Binding<Bool> {
    Binding(
      get: { store.sessionList.folded.contains(id) },
      set: { store.send(.sessionList(.foldChanged(id, $0)), animation: .default) })
  }
}

private struct Way: View {
  let title: String
  var note: String?
  var isHeading = false
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 2) { name; count }
        Spacer(minLength: 8)
      } else {
        name
        Spacer(minLength: 8)
        count
      }
      Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
        .foregroundStyle(isHeading ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
    }
    .contentShape(.rect)
  }

  private var name: some View {
    Text(title).font(isHeading ? .headline : .body).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
  }

  @ViewBuilder private var count: some View {
    if let note {
      Text(note).font(.subheadline).foregroundStyle(isHeading ? Color.accentColor : Color.secondary)
        .fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: true)
    }
  }
}

private struct MacHeading: View {
  let store: StoreOf<ProjectsFeature>
  let mac: SessionList.Mac
  let isFolded: Binding<Bool>?

  var body: some View {
    Section {
      if let status = mac.status { StatusRow(store: store, mac: mac.id, status: status) }
      if mac.isOlder { OlderMacNotice() }
    } header: {
      HStack(alignment: .firstTextBaseline) {
        if let isFolded {
          FoldingHeader(title: mac.name, count: nil, note: isFolded.wrappedValue || (mac.active.isEmpty && mac.status == nil) ? mac.summary : nil, isFolded: isFolded)
        } else {
          Text(mac.name).font(.title3.bold()).foregroundStyle(Color.primary)
          Spacer(minLength: 8)
        }
        Menu("Options for \(mac.name)", systemImage: "ellipsis.circle") {
          Button("Notifications…", systemImage: "bell") { store.send(.push(.settingsShown(mac.id))) }
          Button("Forget This Mac", systemImage: "trash", role: .destructive) { store.send(.forgetTapped(mac.id)) }
        }
        .labelStyle(.iconOnly)
      }
      .padding(.top, 12)
    }
  }
}

private struct StatusRow: View {
  let store: StoreOf<ProjectsFeature>
  let mac: PairedMac.ID
  let status: ConnectionStatus

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        if status.isWorking { ProgressView() }
        Text(status.text).font(.callout).foregroundStyle(status.isStopped ? .primary : .secondary)
      }
      if status.isStopped {
        ViewThatFits(in: .horizontal) {
          HStack { buttons }
          VStack(alignment: .leading) { buttons }
        }
        .buttonStyle(.bordered)
      }
    }
  }

  @ViewBuilder private var buttons: some View {
    Button("Try Again") { store.send(.macs(.element(id: mac, action: .tryAgainTapped))) }
    Button("Forget This Mac", role: .destructive) { store.send(.forgetTapped(mac)) }
  }
}

private struct SessionRow: View {
  let session: SessionList.Session
  let isWaiting: Bool
  let isOpen: Bool
  @Binding var isUnfolded: Bool
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    Label {
      WithState(word: session.state == .waiting ? nil : session.state.word, isOpen: isOpen) {
        VStack(alignment: .leading, spacing: 2) {
          if isWaiting { Text(session.project).fontWeight(.semibold) }
          Text(session.title).font(isWaiting ? .subheadline : .body).lineLimit(textSize.isAccessibilitySize ? nil : 2)
          place.font(.caption).foregroundStyle(quietly)
          if !session.subagents.isEmpty { subagents }
        }
      }
    } icon: {
      Image(systemName: session.state.symbol)
        .foregroundStyle(isOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(session.state.color))
        .accessibilityLabel(session.state.words)
    }
    .hangingIconLabelsAtAccessibilitySizes()
  }

  private var quietly: AnyShapeStyle { isOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary) }

  @ViewBuilder private var place: some View {
    if isWaiting, let mac = session.mac {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 4) {
          if let worktree = session.worktree {
            Text(worktree).lineLimit(1).truncationMode(.middle).frame(idealWidth: 110)
            Text("·")
          }
          Text(mac).lineLimit(1).fixedSize()
        }
        VStack(alignment: .leading, spacing: 2) {
          worktree
          Text(mac)
        }
      }
    } else {
      worktree
    }
  }

  @ViewBuilder private var worktree: some View {
    if let worktree = session.worktree {
      Text(worktree).lineLimit(textSize.isAccessibilitySize ? nil : 1).truncationMode(.middle)
    }
  }

  private var subagents: some View {
    VStack(alignment: .leading, spacing: 4) {
      Button { isUnfolded.toggle() } label: {
        HStack(spacing: 6) {
          Text(session.subagents.count == 1 ? "1 subagent working" : "\(session.subagents.count) subagents working")
          Image(systemName: "chevron.right").imageScale(.small).rotationEffect(.degrees(isUnfolded ? 90 : 0))
        }
        .foregroundStyle(isOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.accentColor))
        .padding(.vertical, 4)
        .contentShape(.rect)
      }
      .buttonStyle(.borderless)
      if isUnfolded { ForEach(session.subagents, id: \.self) { Text($0).foregroundStyle(quietly) } }
    }
    .font(.subheadline)
  }
}

private struct WithState<Words: View>: View {
  let word: String?
  let isOpen: Bool
  @ViewBuilder let words: Words
  @Environment(\.dynamicTypeSize) private var textSize

  var body: some View {
    if textSize.isAccessibilitySize {
      VStack(alignment: .leading, spacing: 2) { words; state }
    } else {
      HStack(alignment: .firstTextBaseline, spacing: 8) { words; Spacer(minLength: 0); state }
    }
  }

  @ViewBuilder private var state: some View {
    if let word {
      Text(word).font(.subheadline).foregroundStyle(isOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)).fixedSize()
        .accessibilityHidden(true)
    }
  }
}

private struct ProjectsPage: View {
  let content: SessionList
  let title: String
  let subtitle: String
  let onOpen: (ListPlace) -> Void

  var body: some View {
    List {
      ForEach(content.macs) { mac in
        Section {
          if let status = mac.status { Text(status.text).font(.callout).foregroundStyle(.secondary) }
          ForEach(mac.projects) { project in
            Button { onOpen(project.place) } label: {
              Way(title: project.name, note: project.count == 0 ? nil : project.count == 1 ? "1 session" : "\(project.count) sessions")
            }
            .foregroundStyle(.primary)
          }
        } header: {
          Text(mac.name).foregroundStyle(Color.primary)
        }
      }
    }
    .modifier(PageStyle())
    .navigationTitle(title)
    .navigationSubtitle(subtitle)
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct FoldingHeader: View {
  let title: String
  let count: Int?
  var note: String?
  @Binding var isFolded: Bool

  var body: some View {
    Button {
      isFolded.toggle()
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: "chevron.right")
          .font(.caption.weight(.semibold))
          .rotationEffect(.degrees(isFolded ? 0 : 90))
          .foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.title3.bold()).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
          if let note { Text(note).font(.caption).foregroundStyle(Color.secondary) }
        }
        if let count { Text(count.formatted()).monospacedDigit().foregroundStyle(Color.secondary) }
        Spacer(minLength: 0)
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel([title, count?.formatted(), isFolded ? note : nil].compactMap(\.self).joined(separator: ", "))
    .accessibilityValue(isFolded ? "Folded" : "Open")
    .accessibilityAddTraits(.isHeader)
    .help(isFolded ? "Show \(title)" : "Fold \(title)")
  }
}

struct ProjectPage: View {
  @Bindable var store: StoreOf<ProjectsFeature>
  let place: ListPlace

  var body: some View {
    let project = ProjectDetails(store.state, place)
    ScrollViewReader { list in
      page(project).task(id: store.unread.worktree) {
        if let marked = store.unread.worktree { list.scrollTo(marked, anchor: .center) }
      }
    }
  }

  private func page(_ project: ProjectDetails) -> some View {
    List(selection: $store.openTab.sending(\.tabOpened)) {
      if let status = project.status {
        Section { Text(status.text).font(.callout).foregroundStyle(.secondary) }
      }
      ForEach(project.worktrees) { worktree in
        Section {
          ForEach(worktree.tabs) { tab in PageTabRow(tab: tab, state: project.states[tab.id], isOpen: store.openTab == tab.id && UIDevice.current.userInterfaceIdiom == .pad).tag(tab.id).tabRowActions(tab) }
          if let pullRequest = worktree.pullRequest {
            Button {
              store.send(.pullRequests(.shownChanged(worktree.place)))
            } label: {
              Label("Pull Request \(pullRequest.number), \(pullRequest.state)", systemImage: "arrow.triangle.pull")
            }
          }
          WorktreeActions(store: store, worktree: worktree)
            .listRowBackground(store.unread.worktree == worktree.place ? Color(uiColor: .systemGray).opacity(0.35) : nil)
            .id(worktree.place)
        } header: {
          VStack(alignment: .leading, spacing: 2) {
            Text(worktree.name).foregroundStyle(Color.primary)
            if let branch = worktree.branch {
              Text(branch).font(.caption.monospaced()).foregroundStyle(Color.secondary)
            }
          }
          .textCase(nil)
        }
      }
    }
    .modifier(PageStyle())
    .navigationTitle(project.name)
    .navigationSubtitle(project.mac)
    .navigationBarTitleDisplayMode(.inline)
  }
}

private struct PageStyle: ViewModifier {
  func body(content: Content) -> some View {
    if UIDevice.current.userInterfaceIdiom == .pad {
      content.listStyle(.sidebar).scrollContentBackground(.hidden).background(Color(uiColor: .secondarySystemBackground))
    } else {
      content
    }
  }
}

private struct PageTabRow: View {
  let tab: TabContent
  let state: SessionList.State?
  let isOpen: Bool

  var body: some View {
    Label {
      WithState(word: state?.word, isOpen: isOpen) { Text(tab.title) }
    } icon: {
      Image(systemName: state?.symbol ?? "terminal")
        .foregroundStyle(isOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(state?.color ?? .secondary))
        .accessibilityLabel(state?.words ?? "Terminal")
    }
    .hangingIconLabelsAtAccessibilitySizes()
  }
}

private struct WorktreeActions: View {
  let store: StoreOf<ProjectsFeature>
  let worktree: WorktreeContent

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) { conversation; files; tab }
      VStack(alignment: .leading, spacing: 8) {
        conversation
        HStack(spacing: 8) { files; tab }
      }
      VStack(alignment: .leading, spacing: 12) { conversation; files; tab }
    }
    .buttonStyle(.bordered)
    .font(.subheadline)
  }

  private var conversation: some View {
    Button("New Conversation") { store.send(.chatStart(.newTapped(worktree.place))) }
      .accessibilityLabel("New Conversation in \(worktree.name)")
  }

  @ViewBuilder private var files: some View {
    if let files = worktree.files {
      Button("Files") { store.send(.filesTapped(files)) }
        .accessibilityLabel("Files of \(worktree.name)")
    }
  }

  private var tab: some View {
    Menu("New Tab") {
      ForEach(NewTabMenuContent(accounts: store.macs[id: worktree.mac]?.snapshot?.claudeAccounts).items) { item in
        Button(item.title, systemImage: item.systemImage) {
          store.send(.tabs(.newTapped(worktree.mac, worktree: worktree.id, item.kind)))
        }
      }
    }
    .accessibilityLabel("New Tab in \(worktree.name)")
  }
}

@MainActor
struct ProjectDetails {
  var name = "Project"
  var mac = ""
  var status: ConnectionStatus?
  var worktrees: [WorktreeContent] = []
  var states: [ProjectsFeature.OpenTab: SessionList.State] = [:]

  init(_ state: ProjectsFeature.State, _ place: ListPlace) {
    guard let mac = state.macs[id: place.mac] else { return }
    self.mac = mac.shownName
    status = ConnectionStatus(mac)
    guard let project = mac.snapshot?.repositories.first(where: { $0.id == place.project }) else { return }
    name = project.name
    worktrees = project.worktrees.map { WorktreeContent($0, mac: mac.id) }
    let unread = Set(UnreadContent(state).macs.flatMap(\.items).compactMap(\.tab))
    for tab in project.worktrees.flatMap(\.tabs) where !tab.agents.isEmpty {
      states[ProjectsFeature.OpenTab(mac: mac.id, tab: tab.id)] = SessionList.state(tab, isUnread: unread.contains(tab.id))
    }
  }
}

@MainActor
struct SessionList {
  enum State {
    case waiting, stopped, unread, working, idle

    var words: String {
      switch self {
      case .waiting: "Waiting for you"
      case .stopped: "Stopped with an error"
      case .unread: "Unread"
      case .working: "Working"
      case .idle: "Idle"
      }
    }
    var word: String? {
      switch self {
      case .waiting: "Waiting"
      case .stopped: "Stopped"
      case .working: "Working"
      case .unread, .idle: nil
      }
    }
    var symbol: String {
      switch self {
      case .waiting: "exclamationmark.bubble.fill"
      case .stopped: "exclamationmark.triangle.fill"
      case .unread: "circlebadge.fill"
      case .working: "ellipsis.bubble"
      case .idle: "bubble.left"
      }
    }
    var color: Color {
      switch self {
      case .waiting: .orange
      case .stopped: .red
      case .unread: .blue
      case .working, .idle: .secondary
      }
    }
  }

  struct Session: Identifiable {
    var id: ProjectsFeature.OpenTab { tab.id }
    var tab: TabContent
    var place: ListPlace
    var project: String
    var title: String
    var worktree: String?
    var mac: String?
    var state: State
    var subagents: [String]
  }

  struct Project: Identifiable {
    var id: ListPlace { place }
    var place: ListPlace
    var name: String
    var worktrees: Int
    var count = 0
    var sessions: [Session] = []
  }

  struct Mac: Identifiable {
    var id: PairedMac.ID
    var name: String
    var status: ConnectionStatus?
    var isOlder: Bool
    var projects: [Project]
    var active: [Project] { projects.filter { !$0.sessions.isEmpty } }
    var summary: String {
      let count = active.map(\.sessions.count).reduce(0, +)
      return status != nil ? "Not up to date" : count == 0 ? "No other sessions" : count == 1 ? "1 session" : "\(count) sessions"
    }
  }

  var workspaces: [String] = []
  var waiting: [Session] = []
  var waitingElsewhere = 0
  var macs: [Mac] = []
  var unread = 0
  var projectCount: Int { macs.map(\.projects.count).reduce(0, +) }
  var isQuiet: Bool {
    waiting.isEmpty && macs.contains { $0.status == nil } && macs.allSatisfy(\.active.isEmpty)
  }

  init(_ state: ProjectsFeature.State, workspace: String) {
    let news = UnreadContent(state)
    unread = news.count
    let unreadTabs = Set(news.macs.flatMap(\.items).compactMap(\.tab))
    let shown = state.shownMacs
    for mac in shown {
      for name in (mac.snapshot?.workspaces ?? []).map(\.name) where !workspaces.contains(name) { workspaces.append(name) }
    }
    if !workspace.isEmpty, !workspaces.contains(workspace) { workspaces.append(workspace) }
    for mac in shown {
      let status = ConnectionStatus(mac)
      let spaces = mac.snapshot?.workspaces ?? []
      var projects: [Project] = []
      for reported in mac.snapshot?.repositories ?? [] {
        let isShown = workspace.isEmpty || workspace == spaces.first { $0.id == reported.workspaceID }?.name
        let place = ListPlace(mac: mac.id, project: reported.id)
        var project = Project(place: place, name: reported.name, worktrees: reported.worktrees.count)
        for tree in reported.worktrees {
          for tab in tree.tabs where !tab.agents.isEmpty && mac.showsSessions {
            let state = Self.state(tab, isUnread: unreadTabs.contains(tab.id))
            let session = Session(
              tab: TabContent(tab, mac: mac.id), place: place, project: reported.name, title: tab.title,
              worktree: reported.worktrees.count > 1 ? tree.name : nil, mac: shown.count > 1 ? mac.shownName : nil,
              state: state, subagents: ProjectListPrototype.showsSubagents ? Self.madeUp[tab.title] ?? [] : [])
            project.count += 1
            if state != .waiting, state != .stopped { project.sessions.append(session) }
            else if isShown { waiting.append(session) } else { waitingElsewhere += 1 }
          }
        }
        if isShown { projects.append(project) }
      }
      guard workspace.isEmpty || !projects.isEmpty || status != nil else { continue }
      macs.append(
        Mac(
          id: mac.id, name: mac.shownName, status: status, isOlder: mac.snapshot?.reportsNews == false, projects: projects))
    }
  }

  static func state(_ tab: MacSnapshot.Tab, isUnread: Bool) -> State {
    if tab.isAwaitingInput { return .waiting }
    if tab.agents.contains(where: { $0.activity == .error }) { return .stopped }
    if tab.agents.contains(where: { [.busy, .compacting].contains($0.activity) }) { return .working }
    return isUnread ? .unread : .idle
  }

  fileprivate static let madeUp = [
    "Rethink the projects list on the phone": ["Read the present list", "Compare two layouts", "Take pictures at the largest text"],
    "Why do gates stay for two hours": ["Look for the longest wait in the gate"],
  ]
}

extension MacConnectionFeature.State {
  var showsSessions: Bool {
    guard snapshot != nil, snapshotProblem == nil else { return false }
    switch phase {
    case .connected: return true
    case .idle, .connecting, .waiting: return !schedule.hasFailedAgain
    case .stopped: return false
    }
  }
}
#endif
