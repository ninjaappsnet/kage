import SwiftUI

/// The Home button and the add menu on a machine heading.
struct SidebarMachineHeadingButtons: View {
  let machineName: String
  let perform: (SidebarMachineHeadingCommand) -> Void

  var body: some View {
    HStack(spacing: 2) {
      Button {
        perform(.homeTerminal)
      } label: {
        Image(systemName: "house")
          .accessibilityLabel("Home Terminal on \(machineName)")
      }
      .help(SidebarMachineHeadingCommand.homeTerminal.help(machineName: machineName))
      Menu {
        SidebarMachineHeadingMenuItems(machineName: machineName, perform: perform, includesHome: false)
      } label: {
        Image(systemName: "plus")
          .accessibilityLabel("Add a project to \(machineName)")
      }
      .menuStyle(.button)
      .menuIndicator(.hidden)
      .fixedSize()
      .help("Add a folder or repository to \(machineName), or clone one there")
    }
    .buttonStyle(.plain)
    .foregroundStyle(.secondary)
    .imageScale(.small)
  }
}

/// The heading's commands as menu items, for the add menu and the heading's context menu.
struct SidebarMachineHeadingMenuItems: View {
  let machineName: String
  let perform: (SidebarMachineHeadingCommand) -> Void
  var includesHome = true

  var body: some View {
    Button("Add Folder or Repository…", systemImage: "folder.badge.plus") { perform(.addFolder) }
      .help(SidebarMachineHeadingCommand.addFolder.help(machineName: machineName))
    Button("Clone Repository…", systemImage: "square.and.arrow.down") { perform(.cloneRepository) }
      .help(SidebarMachineHeadingCommand.cloneRepository.help(machineName: machineName))
    if includesHome {
      Divider()
      Button("Home Terminal", systemImage: "house") { perform(.homeTerminal) }
        .help(SidebarMachineHeadingCommand.homeTerminal.help(machineName: machineName))
    }
  }
}

extension SidebarMachineHeadingCommand {
  func help(machineName: String) -> String {
    switch self {
    case .addFolder: "Add a folder or repository that is on \(machineName)"
    case .cloneRepository: "Clone a repository into a folder on \(machineName)"
    case .homeTerminal: "Open a terminal in \(machineName)'s home folder (~), outside any project"
    }
  }
}
