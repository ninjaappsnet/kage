import ComposableArchitecture
import OrderedCollections
import SupacodeSettingsShared
import SwiftUI

/// A machine's heading at the top level of the sidebar: "This Mac" and every
/// remote host get this same row, as peers: the machine glyph and the name in
/// title weight, both in the machine's colour (`sidebarMachineStyle`), a
/// host's status mark, an optional accessory (the workspace picker) and, on
/// the right, what a collapsed machine hides plus the disclosure chevron. A
/// plain, unselectable row in the sidebar `List`; everything but the
/// accessory toggles it.
struct SidebarMachineHeading<Accessory: View>: View {
  let title: String
  let systemImage: String
  /// A remote host's connection state, shown right after its name.
  var status: RemoteKageHostIndicator?
  @Binding var isExpanded: Bool
  /// Shown on the right while the machine is collapsed ("3 projects").
  var summary: String?
  /// Marks a collapsed machine that hides an agent waiting for input.
  var isAwaitingInput = false
  /// Marks a collapsed machine that hides unread notifications.
  var hasUnreadNotifications = false
  /// A rule above the heading, separating this machine from the one before.
  var showsDivider = false
  /// Runs the heading's Home button and add menu; nil shows neither.
  var commands: SidebarMachineHeadingCommands?
  @ViewBuilder var accessory: Accessory
  @Environment(\.sidebarMachineStyle) private var machineStyle

  /// The machine's colour on its glyph and name; nil draws them neutral.
  private var tint: RepositoryColor? { machineStyle?.headingTint }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if showsDivider {
        Divider()
      }
      headingRow
    }
    .padding(.top, showsDivider ? 4 : 8)
    .padding(.bottom, 2)
    .contentShape(.rect)
    .contextMenu {
      if let commands {
        SidebarMachineHeadingMenuItems(machineName: title, perform: commands.perform)
      }
    }
    .selectionDisabled()
    .moveDisabled(true)
  }

  private var headingRow: some View {
    HStack(spacing: 6) {
      toggleButton {
        HStack(spacing: 6) {
          SidebarMachineGlyph(systemImage: systemImage, tint: tint)
          Text(title)
            .appFont(.title3, weight: .semibold)
            .foregroundStyle(tint.map { AnyShapeStyle($0.color) } ?? AnyShapeStyle(.primary))
            .lineLimit(1)
            .fixedSize()
          if let status {
            Image(systemName: status.systemImage)
              .imageScale(.small)
              .foregroundStyle(status.tint.color)
              .accessibilityHidden(true)
          }
        }
      }
      .accessibilityLabel(status.map { "\(title), \($0.label)" } ?? title)
      .accessibilityValue(isExpanded ? "expanded" : "collapsed")
      .accessibilityAddTraits(.isHeader)
      accessory
        .layoutPriority(1)
      toggleButton {
        HStack(spacing: 6) {
          Spacer(minLength: 4)
          if !isExpanded {
            if isAwaitingInput {
              RemoteKageAwaitingInputMark()
            }
            if hasUnreadNotifications {
              SidebarUnreadDot()
            }
            if let summary {
              Text(summary)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
        }
        .contentShape(.rect)
      }
      // The leading button already announces the machine; this one only
      // widens the click target.
      .accessibilityHidden(true)
      if let commands {
        SidebarMachineHeadingButtons(machineName: title, perform: commands.perform)
      }
      toggleButton {
        SidebarDisclosureChevron(isExpanded: isExpanded)
          .contentShape(.rect)
      }
      .accessibilityHidden(true)
    }
  }

  private var helpText: String {
    let action = isExpanded ? "Collapse \(title)" : "Expand \(title)"
    guard let status else { return action }
    return "\(status.help)\n\(action)"
  }

  private func toggleButton<ButtonLabel: View>(@ViewBuilder label: () -> ButtonLabel) -> some View {
    Button {
      withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
    } label: {
      label()
    }
    .buttonStyle(.plain)
    .help(helpText)
  }
}

extension SidebarMachineHeading where Accessory == EmptyView {
  init(
    title: String,
    systemImage: String,
    status: RemoteKageHostIndicator? = nil,
    isExpanded: Binding<Bool>,
    summary: String? = nil,
    isAwaitingInput: Bool = false
  ) {
    self.init(
      title: title,
      systemImage: systemImage,
      status: status,
      isExpanded: isExpanded,
      summary: summary,
      isAwaitingInput: isAwaitingInput,
      accessory: { EmptyView() }
    )
  }
}

/// This Mac's heading. Kept under this name so the one call in
/// `SidebarListView` needs no change.
struct SidebarMachineGroupHeader<Accessory: View>: View {
  let group: SidebarMachineGroup
  @Binding var isExpanded: Bool
  var summary: String?
  var isAwaitingInput = false
  var commands: SidebarMachineHeadingCommands?
  @ViewBuilder var accessory: Accessory

  var body: some View {
    SidebarMachineHeading(
      title: group.title,
      systemImage: group.systemImage,
      isExpanded: $isExpanded,
      summary: summary,
      isAwaitingInput: isAwaitingInput,
      commands: commands,
      accessory: { accessory }
    )
  }
}

/// The workspace picker's label wherever it sits on a machine heading:
/// "· <workspace> ⌃⌄". Shared by This Mac and the remote hosts so both read
/// the same.
struct SidebarWorkspaceMenuLabel: View {
  let title: String

  var body: some View {
    HStack(spacing: 4) {
      Text("·")
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text(SidebarWorkspacePicker.bandTitle(title))
        .appFont(.footnote, weight: .medium)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
      Image(systemName: "chevron.up.chevron.down")
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .accessibilityHidden(true)
    }
    .contentShape(.rect)
  }
}

/// The workspace picker on This Mac's heading. Same menu and prompt as the
/// pinned strip (`WorkspacePickerMenu`); only the label differs.
struct SidebarWorkspaceBandMenu: View {
  let store: StoreOf<RepositoriesFeature>

  private var activeTitle: String {
    let sidebar = store.state.sidebar
    return SidebarWorkspacePicker.title(
      activeWorkspaceName: sidebar.activeWorkspaceID.flatMap { sidebar.workspaces[$0]?.name })
  }

  var body: some View {
    WorkspacePickerMenu(store: store) { title in
      SidebarWorkspaceMenuLabel(title: title)
    }
    // A SwiftUI-drawn label (`.button` + plain): the `.borderlessButton` style
    // hands the label to AppKit, which drops everything but the first image.
    .menuStyle(.button)
    .buttonStyle(.plain)
    .menuIndicator(.hidden)
    .accessibilityLabel("Switch workspace")
    .accessibilityValue(activeTitle)
    .help("Switch workspace (now \(activeTitle)): create, rename, or delete one to filter the projects shown")
  }
}

/// The orange unread mark local worktree rows show, for remote rows and a
/// collapsed host heading.
struct SidebarUnreadDot: View {
  var body: some View {
    Circle()
      .fill(.orange)
      .frame(width: 6, height: 6)
      .accessibilityLabel("Unread notifications")
  }
}

/// The disclosure chevron of the machine headings and branch groups.
struct SidebarDisclosureChevron: View {
  let isExpanded: Bool

  var body: some View {
    Image(systemName: "chevron.right")
      .imageScale(.small)
      .fontWeight(.semibold)
      .foregroundStyle(.secondary)
      .rotationEffect(.degrees(isExpanded ? 90 : 0))
      .accessibilityHidden(true)
  }
}

#Preview("Machine headings") {
  List {
    SidebarMachineHeading(title: "This Mac", systemImage: "laptopcomputer", isExpanded: .constant(true))
    SidebarMachineHeading(
      title: "mini-1",
      systemImage: "desktopcomputer",
      status: .make(status: .online, snapshot: nil),
      isExpanded: .constant(false),
      summary: "4 projects",
      isAwaitingInput: true
    )
  }
  .listStyle(.sidebar)
  .frame(width: 260, height: 160)
}
