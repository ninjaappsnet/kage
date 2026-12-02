import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Settings → Remote Hosts → Sidebar Colors: each machine's colour and where it shows.
struct RemoteKageMachineColorsSection: View {
  let store: StoreOf<RemoteKageSettingsFeature>

  var body: some View {
    Section {
      LabeledContent("This Mac") {
        SidebarMachineColorSwatches(machine: "This Mac", selection: store.thisMacShownColor) {
          store.send(.thisMacColorChanged($0))
        }
      }
      ForEach(store.coloredHosts) { host in
        LabeledContent(host.name) {
          SidebarMachineColorSwatches(machine: host.name, selection: host.color ?? .none) {
            store.send(.hostColorChanged(host.id, $0))
          }
        }
      }
      Toggle("Color machine headings", isOn: visual(\.headingColor))
        .help("Draw each machine's glyph and name in its colour")
      Toggle("Tint machine rows", isOn: visual(\.rowTint))
        .help("Shade each machine's rows with its colour")
      Toggle("Color tree lines", isOn: visual(\.guideColor))
        .help("Draw each machine's tree lines in its colour")
    } header: {
      Text("Sidebar Colors")
    } footer: {
      Text("With remote hosts set up, the sidebar marks every machine with its colour.")
    }
  }

  private func visual(_ keyPath: WritableKeyPath<SidebarMachineVisuals, Bool>) -> Binding<Bool> {
    Binding(
      get: { store.visuals[keyPath: keyPath] },
      set: { isOn in
        var visuals = store.visuals
        visuals[keyPath: keyPath] = isOn
        store.send(.visualsChanged(visuals))
      }
    )
  }
}

/// None plus the predefined colours, the chosen one ringed.
struct SidebarMachineColorSwatches: View {
  let machine: String
  let selection: SidebarMachineColor
  let onSelect: (SidebarMachineColor) -> Void

  var body: some View {
    HStack(spacing: 8) {
      swatch(.none)
      ForEach(SidebarMachineColors.order, id: \.self) { color in
        swatch(.tint(color))
      }
    }
  }

  private func swatch(_ choice: SidebarMachineColor) -> some View {
    let isSelected = selection == choice
    return Button {
      onSelect(choice)
    } label: {
      Group {
        if let color = choice.color {
          Circle().fill(color.color)
        } else {
          Image(systemName: "circle.slash")
            .resizable()
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
      }
      .frame(width: 16, height: 16)
      .padding(3)
      .overlay {
        if isSelected {
          Circle().strokeBorder(.primary, lineWidth: 2)
        }
      }
      .contentShape(.circle)
    }
    .buttonStyle(.plain)
    .help("Show \(machine) in \(choice.displayName)")
    .accessibilityLabel("\(machine): \(choice.displayName)")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }
}

extension SidebarMachineColor {
  var displayName: String {
    switch self {
    case .tint(let color): color.rawValue.capitalized
    case .none: "no colour"
    }
  }
}
